import 'dart:async';
import 'dart:convert';

import 'package:ar_rest_api_client/src/rest_auth.dart';
import 'package:ar_rest_api_client/src/rest_exception.dart';
import 'package:ar_rest_api_client/src/rest_method.dart';
import 'package:ar_rest_api_client/src/rest_request.dart';
import 'package:ar_rest_api_client/src/retry_policy.dart';
import 'package:ar_rest_api_client/src/web_socket/connect_web.dart'
    if (dart.library.io) 'package:ar_rest_api_client/src/web_socket/connect_io.dart';
import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';

/// Connection state of a [RestWebSocket].
enum RestWebSocketState {
  /// Not connected yet; call [RestWebSocket.connect].
  idle,

  /// The first connection is being opened.
  connecting,

  /// Connected; messages flow.
  connected,

  /// The connection was lost and is being opened again.
  reconnecting,

  /// Closed by [RestWebSocket.close] or after giving up reconnecting.
  closed,
}

/// When and how often a [RestWebSocket] reconnects after losing the
/// connection.
final class ReconnectPolicy {
  /// Creates a policy. [maxAttempts] `null` reconnects until closed.
  new({
    this.maxAttempts,
    Duration baseDelay = const Duration(seconds: 1),
    Duration maxDelay = const Duration(seconds: 30),
    double jitter = 0.2,
  }) : _backoff = RetryPolicy(
         baseDelay: baseDelay,
         maxDelay: maxDelay,
         jitter: jitter,
       );

  /// Never reconnect.
  static final none = ReconnectPolicy(maxAttempts: 0);

  /// Attempts in a row before giving up; `null` for no limit.
  final int? maxAttempts;

  final RetryPolicy _backoff;

  /// Delay before reconnect [attempt] (starting at 1): exponential backoff
  /// with jitter, capped at the maximum delay.
  Duration delayFor(int attempt) => _backoff.delayFor(attempt);

  /// Whether reconnect [attempt] (starting at 1) is allowed.
  bool allows(int attempt) => maxAttempts == null || attempt <= maxAttempts!;
}

/// A WebSocket that authenticates, decodes JSON, pings and reconnects.
///
/// ```dart
/// final socket = RestWebSocket(
///   uri: Uri.parse('ws://printer.local:7125/websocket'),
///   auth: ApiKeyAuth.header(apiKey),
///   commandsOnConnect: () => [
///     {'jsonrpc': '2.0', 'method': 'server.info', 'id': 1},
///   ],
/// );
/// socket.json.listen(print);
/// await socket.connect();
/// ```
///
/// [auth] is applied on every (re)connect, so refreshed tokens are used.
/// Browsers cannot send handshake headers; use query authentication there.
/// A closed socket cannot be opened again; create a new one.
final class RestWebSocket {
  /// Creates a socket for [uri] (`ws://` or `wss://`).
  new({
    required this.uri,
    this.auth,
    Map<String, String> headers = const {},
    this.protocols,
    this.pingInterval,
    this.pingMessage,
    this.commandsOnConnect,
    ReconnectPolicy? reconnect,
    this.connectTimeout = const Duration(seconds: 15),
    this.certificateSha256,
    RestWebSocketConnector? connector,
  }) : headers = Map.unmodifiable(headers),
       reconnect = reconnect ?? ReconnectPolicy(),
       _connector =
           connector ??
           ((uri, {required headers, protocols}) => connectWebSocket(
             uri,
             headers: headers,
             protocols: protocols,
             certificateSha256: certificateSha256,
           ));

  /// Server URI.
  final Uri uri;

  /// Authentication applied to the handshake.
  final RestAuth? auth;

  /// Extra handshake headers (ignored in browsers).
  final Map<String, String> headers;

  /// WebSocket sub-protocols.
  final Iterable<String>? protocols;

  /// Interval for [pingMessage]; `null` sends no pings.
  final Duration? pingInterval;

  /// Builds the keep-alive message sent every [pingInterval].
  final Object? Function()? pingMessage;

  /// Messages sent after every (re)connect, for example subscriptions.
  final Iterable<Object?> Function()? commandsOnConnect;

  /// Reconnect behaviour after the connection was lost.
  final ReconnectPolicy reconnect;

  /// Maximum time to open a connection.
  final Duration connectTimeout;

  /// SHA-256 fingerprint of a self-signed server certificate to trust
  /// (`wss://` on VM/Flutter native only), see `createPinnedClient`.
  final String? certificateSha256;

  final RestWebSocketConnector _connector;

  final _messages = StreamController<Object?>.broadcast();
  final _states = StreamController<RestWebSocketState>.broadcast();

  RestWebSocketConnection? _connection;
  // Cancelled in _detach().
  // ignore: cancel_subscriptions
  StreamSubscription<Object?>? _subscription;
  Timer? _pingTimer;
  Completer<void>? _wakeUp;
  RestWebSocketState _state = RestWebSocketState.idle;
  var _closing = false;
  Object? _lastError;

  late final RestRequest _request = RestRequest(
    method: RestMethod.get,
    uri: uri,
  );

  /// Current state.
  RestWebSocketState get state => _state;

  /// State changes.
  Stream<RestWebSocketState> get states => _states.stream;

  /// Whether messages can be sent.
  bool get isConnected => _state == RestWebSocketState.connected;

  /// The error that ended the last connection or connection attempt.
  Object? get lastError => _lastError;

  /// Raw messages (`String` or `List<int>`) of all connections.
  Stream<Object?> get messages => _messages.stream;

  /// Messages decoded as JSON. Invalid JSON is reported as a
  /// [RestDecodeException] error event.
  Stream<Object?> get json => messages.transform(
    StreamTransformer.fromHandlers(
      handleData: (data, sink) {
        final text = data is List<int> ? utf8.decode(data) : '$data';
        try {
          sink.add(jsonDecode(text));
        } on FormatException catch (e) {
          sink.addError(
            RestDecodeException(_request, message: 'Invalid JSON', cause: e),
          );
        }
      },
    ),
  );

  /// Opens the connection.
  ///
  /// Throws a [RestUnreachableException] or [RestTimeoutException] if the
  /// first connection fails; later losses are handled by [reconnect].
  Future<void> connect() async {
    if (_state != RestWebSocketState.idle) {
      throw StateError('RestWebSocket.connect() was already called');
    }
    _setState(RestWebSocketState.connecting);
    try {
      await _open();
    } on Object {
      await _finish();
      rethrow;
    }
  }

  /// Sends [message]: strings and byte lists as they are, anything else as
  /// JSON. Throws a [StateError] while not connected.
  void send(Object? message) {
    final connection = _connection;
    if (connection == null || !isConnected) {
      throw StateError('RestWebSocket is not connected');
    }
    connection.add(
      message is String || message is List<int> ? message : jsonEncode(message),
    );
  }

  /// Closes the connection and the streams; stops reconnecting.
  Future<void> close([int? code, String? reason]) async {
    if (_closing) return;
    _closing = true;
    final wakeUp = _wakeUp;
    if (wakeUp != null && !wakeUp.isCompleted) wakeUp.complete();
    final connection = _connection;
    await _detach();
    await connection?.close(code, reason);
    await _finish();
  }

  Future<void> _open() async {
    final handshake = {
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    };
    var target = uri;
    final auth = this.auth;
    if (auth != null) {
      final context = RestAuthContext(uri: uri, headers: handshake);
      await auth.apply(context);
      if (context.queryParameters.isNotEmpty) {
        target = uri.replace(
          queryParameters: {
            ...uri.queryParametersAll,
            ...context.queryParameters,
          },
        );
      }
    }

    final RestWebSocketConnection connection;
    try {
      connection = await _connector(
        target,
        headers: handshake,
        protocols: protocols,
      ).timeout(connectTimeout);
    } on TimeoutException {
      throw RestTimeoutException(_request, timeout: connectTimeout);
    } on RestException {
      rethrow;
    } on Exception catch (e) {
      throw RestUnreachableException(_request, cause: e);
    }

    if (_closing) {
      await connection.close();
      return;
    }
    _connection = connection;
    _subscription = connection.stream.listen(
      _messages.add,
      onError: (Object error) {
        _lastError = error;
        unawaited(_lost());
      },
      onDone: () => unawaited(_lost()),
      cancelOnError: true,
    );
    _setState(RestWebSocketState.connected);
    (commandsOnConnect?.call() ?? const <Object?>[]).forEach(send);
    final interval = pingInterval;
    final ping = pingMessage;
    if (interval != null && ping != null) {
      _pingTimer = Timer.periodic(interval, (_) {
        if (isConnected) send(ping());
      });
    }
  }

  Future<void> _lost() async {
    if (_closing || _connection == null) return;
    await _detach();
    var attempt = 0;
    while (!_closing) {
      attempt++;
      if (!reconnect.allows(attempt)) {
        await close();
        return;
      }
      _setState(RestWebSocketState.reconnecting);
      final wakeUp = _wakeUp = Completer<void>();
      final timer = Timer(reconnect.delayFor(attempt), () {
        if (!wakeUp.isCompleted) wakeUp.complete();
      });
      await wakeUp.future;
      timer.cancel();
      _wakeUp = null;
      if (_closing) return;
      try {
        await _open();
        return;
      } on RestException catch (e) {
        _lastError = e;
      }
    }
  }

  Future<void> _detach() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    final subscription = _subscription;
    _subscription = null;
    _connection = null;
    await subscription?.cancel();
  }

  Future<void> _finish() async {
    _closing = true;
    _setState(RestWebSocketState.closed);
    await _states.close();
    await _messages.close();
  }

  void _setState(RestWebSocketState state) {
    if (_state == state || _states.isClosed) return;
    _state = state;
    _states.add(state);
  }
}

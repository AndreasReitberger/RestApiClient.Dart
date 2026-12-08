import 'dart:async';
import 'dart:convert';

import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';

/// An in-memory WebSocket server for tests of `RestWebSocket` users.
///
/// Pass [connect] as `connector`; every connection attempt creates a
/// [FakeWebSocketConnection] in [connections] unless [refuseNext] is above
/// zero, in which case the attempt fails.
final class FakeWebSocketServer {
  /// All connections, oldest first.
  final List<FakeWebSocketConnection> connections = [];

  /// Number of upcoming connection attempts to refuse.
  int refuseNext = 0;

  final _connected = StreamController<FakeWebSocketConnection>.broadcast();

  /// The newest connection.
  FakeWebSocketConnection get last => connections.last;

  /// Connections as they are opened.
  Stream<FakeWebSocketConnection> get onConnection => _connected.stream;

  /// A [RestWebSocketConnector] backed by this server.
  Future<RestWebSocketConnection> connect(
    Uri uri, {
    required Map<String, String> headers,
    Iterable<String>? protocols,
  }) async {
    if (refuseNext > 0) {
      refuseNext--;
      throw const _RefusedException();
    }
    final connection = FakeWebSocketConnection._(
      uri,
      Map.unmodifiable(headers),
      protocols?.toList(),
    );
    connections.add(connection);
    _connected.add(connection);
    return connection;
  }
}

/// One connection of a [FakeWebSocketServer].
final class FakeWebSocketConnection implements RestWebSocketConnection {
  new _(this.uri, this.headers, this.protocols);

  /// URI the client connected to, including query authentication.
  final Uri uri;

  /// Handshake headers the client sent.
  final Map<String, String> headers;

  /// Requested sub-protocols.
  final List<String>? protocols;

  /// Messages the client sent, in order.
  final List<Object?> sent = [];

  final _toClient = StreamController<Object?>();

  /// Close code from the client, if it closed the connection.
  int? closeCode;

  /// Whether the connection is closed.
  bool get isClosed => _toClient.isClosed;

  /// [sent] messages decoded as JSON.
  List<Object?> get sentJson => [
    for (final message in sent) jsonDecode(message! as String),
  ];

  /// Sends [message] to the client: strings and byte lists as they are,
  /// anything else as JSON.
  void push(Object? message) => _toClient.add(
    message is String || message is List<int> ? message : jsonEncode(message),
  );

  /// Closes the connection from the server side, like a server restart.
  Future<void> drop() => _toClient.close();

  /// Fails the connection with [error], like a network error.
  Future<void> fail([Object error = const _RefusedException()]) async {
    _toClient.addError(error);
    await _toClient.close();
  }

  @override
  Stream<Object?> get stream => _toClient.stream;

  @override
  void add(Object? message) {
    if (isClosed) throw StateError('Connection is closed');
    sent.add(message);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closeCode = code;
    if (!isClosed) await _toClient.close();
  }
}

final class _RefusedException implements Exception {
  const new();

  @override
  String toString() => 'Connection refused (fake)';
}

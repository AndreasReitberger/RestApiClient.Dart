import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

/// One open WebSocket connection, as used by `RestWebSocket`.
///
/// The default implementation wraps a `WebSocketChannel`; tests use
/// `FakeWebSocketServer` from `package:ar_rest_api_client/testing.dart`.
abstract interface class RestWebSocketConnection {
  /// Messages from the server (`String` or `List<int>`). The stream ends
  /// when the connection closes.
  Stream<Object?> get stream;

  /// Sends [message] (`String` or `List<int>`).
  void add(Object? message);

  /// Closes the connection with an optional close [code] and [reason].
  Future<void> close([int? code, String? reason]);
}

/// Opens a [RestWebSocketConnection] to [uri].
///
/// [headers] are sent with the handshake where the platform allows it (not
/// in browsers).
typedef RestWebSocketConnector = Future<RestWebSocketConnection> Function(
  Uri uri, {
  required Map<String, String> headers,
  Iterable<String>? protocols,
});

/// Wraps a connected [WebSocketChannel].
final class ChannelWebSocketConnection implements RestWebSocketConnection {
  /// Wraps [channel].
  new(this.channel);

  /// The wrapped channel.
  final WebSocketChannel channel;

  @override
  Stream<Object?> get stream => channel.stream;

  @override
  void add(Object? message) => channel.sink.add(message);

  @override
  Future<void> close([int? code, String? reason]) async {
    await channel.sink.close(code, reason);
  }
}

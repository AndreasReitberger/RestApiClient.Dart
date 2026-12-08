import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens a WebSocket in the browser. Browsers cannot send handshake
/// headers, so [headers] are ignored: use query authentication there.
Future<RestWebSocketConnection> connectWebSocket(
  Uri uri, {
  required Map<String, String> headers,
  Iterable<String>? protocols,
}) async {
  final channel = WebSocketChannel.connect(uri, protocols: protocols);
  await channel.ready;
  return ChannelWebSocketConnection(channel);
}

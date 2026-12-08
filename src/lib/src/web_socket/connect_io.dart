import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';
import 'package:web_socket_channel/io.dart';

/// Opens a WebSocket with handshake [headers] (VM, Flutter mobile/desktop).
Future<RestWebSocketConnection> connectWebSocket(
  Uri uri, {
  required Map<String, String> headers,
  Iterable<String>? protocols,
}) async {
  final channel = IOWebSocketChannel.connect(
    uri,
    headers: headers,
    protocols: protocols,
  );
  await channel.ready;
  return ChannelWebSocketConnection(channel);
}

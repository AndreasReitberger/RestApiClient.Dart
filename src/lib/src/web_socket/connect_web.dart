import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens a WebSocket in the browser. Browsers cannot send handshake
/// headers, so [headers] are ignored: use query authentication there.
/// Certificate pinning is not available.
Future<RestWebSocketConnection> connectWebSocket(
  Uri uri, {
  required Map<String, String> headers,
  Iterable<String>? protocols,
  String? certificateSha256,
}) async {
  if (certificateSha256 != null) {
    throw UnsupportedError('Certificate pinning is not available on the web');
  }
  final channel = WebSocketChannel.connect(uri, protocols: protocols);
  await channel.ready;
  return ChannelWebSocketConnection(channel);
}

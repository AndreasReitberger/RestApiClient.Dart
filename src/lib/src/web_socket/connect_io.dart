import 'package:ar_rest_api_client/src/security/pinning_io.dart';
import 'package:ar_rest_api_client/src/web_socket/web_socket_connection.dart';
import 'package:web_socket_channel/io.dart';

/// Opens a WebSocket with handshake [headers] (VM, Flutter mobile/desktop).
///
/// [certificateSha256] additionally trusts that pinned certificate.
Future<RestWebSocketConnection> connectWebSocket(
  Uri uri, {
  required Map<String, String> headers,
  Iterable<String>? protocols,
  String? certificateSha256,
}) async {
  final channel = IOWebSocketChannel.connect(
    uri,
    headers: headers,
    protocols: protocols,
    customClient: certificateSha256 == null
        ? null
        : pinnedHttpClient(certificateSha256),
  );
  await channel.ready;
  return ChannelWebSocketConnection(channel);
}

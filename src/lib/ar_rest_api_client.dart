/// Shared REST, server-sent events and WebSocket foundation for Dart API
/// clients.
///
/// The package is the Dart counterpart of the C# `RestApiClientSharp` and is
/// used by `Print3dServer.Dart` and `LexwareOfficeClient.Dart`. Clients use it
/// by composition: they hold a client instance instead of extending it.
library;

export 'src/digest_auth.dart';
export 'src/package_info.dart';
export 'src/rate_limiter.dart';
export 'src/rest_api_client.dart';
export 'src/rest_auth.dart';
export 'src/rest_body.dart';
export 'src/rest_cancel_token.dart';
export 'src/rest_exception.dart';
export 'src/rest_file.dart';
export 'src/rest_hook.dart';
export 'src/rest_method.dart';
export 'src/rest_request.dart';
export 'src/rest_response.dart';
export 'src/retry_policy.dart';
export 'src/security/local_network.dart';
export 'src/security/pinning.dart';
export 'src/sse/event_source.dart';
export 'src/sse/server_sent_event.dart';
export 'src/web_socket/rest_web_socket.dart';
export 'src/web_socket/web_socket_connection.dart';

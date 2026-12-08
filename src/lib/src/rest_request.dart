import 'package:ar_rest_api_client/src/rest_body.dart';
import 'package:ar_rest_api_client/src/rest_method.dart';

/// A request before it is sent, as seen by `RestHook`s.
final class RestRequest {
  /// Creates a request description.
  const new({
    required this.method,
    required this.uri,
    this.headers = const {},
    this.body,
  });

  /// The HTTP method.
  final RestMethod method;

  /// The full request URI including query parameters.
  final Uri uri;

  /// Request headers (lower case names), including default headers.
  final Map<String, String> headers;

  /// The body, if any. Multipart uploads have no [body].
  final RestBody? body;

  @override
  String toString() => 'RestRequest(${method.verb} ${uri.origin}${uri.path})';
}

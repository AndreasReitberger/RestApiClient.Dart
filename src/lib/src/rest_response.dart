import 'dart:convert';
import 'dart:typed_data';

import 'package:ar_rest_api_client/src/rest_request.dart';

/// A response with a fully read body.
final class RestResponse {
  /// Creates a response.
  new({
    required this.request,
    required this.statusCode,
    required this.bodyBytes,
    this.headers = const {},
    this.reasonPhrase,
  });

  /// The request this response answers.
  final RestRequest request;

  /// The HTTP status code.
  final int statusCode;

  /// The reason phrase sent by the server, if any.
  final String? reasonPhrase;

  /// Response headers (lower case names).
  final Map<String, String> headers;

  /// The raw body.
  final Uint8List bodyBytes;

  /// Whether [statusCode] is in the 2xx range.
  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  /// The `content-type` header, if any.
  String? get contentType => headers['content-type'];

  /// The body decoded as UTF-8 (malformed bytes are replaced).
  late final String body = utf8.decode(bodyBytes, allowMalformed: true);

  /// The body decoded as JSON, or `null` for an empty body.
  ///
  /// Throws a [FormatException] if the body is not valid JSON.
  late final Object? json = body.trim().isEmpty ? null : jsonDecode(body);

  /// Converts [json] with [fromJson], for example a model's `fromJson`.
  T decode<T>(T Function(Object? json) fromJson) => fromJson(json);

  /// Converts a JSON object body with [fromJson].
  ///
  /// Throws a [FormatException] if the body is not a JSON object.
  T decodeObject<T>(T Function(Map<String, dynamic> json) fromJson) {
    final value = json;
    if (value is Map<String, dynamic>) return fromJson(value);
    throw FormatException('Expected a JSON object, got ${value.runtimeType}');
  }

  /// Converts a JSON array body item by item with [fromJson].
  ///
  /// Throws a [FormatException] if the body is not a JSON array of objects.
  List<T> decodeList<T>(T Function(Map<String, dynamic> json) fromJson) {
    final value = json;
    if (value is! List) {
      throw FormatException('Expected a JSON array, got ${value.runtimeType}');
    }
    return [
      for (final item in value)
        if (item is Map<String, dynamic>)
          fromJson(item)
        else
          throw FormatException(
            'Expected a JSON object in the array, got ${item.runtimeType}',
          ),
    ];
  }

  @override
  String toString() => 'RestResponse($statusCode, $request)';
}

/// A response whose body is read as a stream, see `RestApiClient.openStream`.
final class RestStreamResponse {
  /// Creates a streamed response.
  const new({
    required this.request,
    required this.statusCode,
    required this.stream,
    this.headers = const {},
    this.contentLength,
  });

  /// The request this response answers.
  final RestRequest request;

  /// The HTTP status code.
  final int statusCode;

  /// Response headers (lower case names).
  final Map<String, String> headers;

  /// Length of the body in bytes, if the server sent it.
  final int? contentLength;

  /// The body. Listen to it exactly once.
  final Stream<List<int>> stream;

  /// Whether [statusCode] is in the 2xx range.
  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

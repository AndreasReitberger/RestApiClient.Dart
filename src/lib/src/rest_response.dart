import 'dart:convert';
import 'dart:typed_data';

import 'package:ar_rest_api_client/src/rest_exception.dart';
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
  /// Throws a [RestDecodeException] if the body is not valid JSON.
  late final Object? json = () {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException catch (error) {
      throw _decodeError('Invalid JSON: ${error.message}', error);
    }
  }();

  /// Returns this response if it is a 2xx response, otherwise throws the
  /// matching [RestException] (see [RestException.fromResponse]).
  ///
  /// Returning the response allows `(await api.get(...)).ensureSuccess()`.
  RestResponse ensureSuccess() {
    final error = RestException.fromResponse(this);
    if (error != null) throw error;
    // Chaining is the purpose of this method.
    // ignore: avoid_returning_this
    return this;
  }

  /// Converts [json] with [fromJson], for example a model's `fromJson`.
  ///
  /// Throws a [RestDecodeException] if the JSON is invalid or [fromJson]
  /// fails with a `FormatException` or a type error (unexpected structure).
  T decode<T>(T Function(Object? json) fromJson) =>
      _guard(() => fromJson(json));

  /// Converts a JSON object body with [fromJson].
  ///
  /// Throws a [RestDecodeException] if the body is not a JSON object.
  T decodeObject<T>(T Function(Map<String, dynamic> json) fromJson) {
    final value = json;
    if (value is Map<String, dynamic>) return _guard(() => fromJson(value));
    throw _decodeError('Expected a JSON object, got ${_kind(value)}');
  }

  /// Converts a JSON array body item by item with [fromJson].
  ///
  /// Throws a [RestDecodeException] if the body is not a JSON array of
  /// objects.
  List<T> decodeList<T>(T Function(Map<String, dynamic> json) fromJson) {
    final value = json;
    if (value is! List) {
      throw _decodeError('Expected a JSON array, got ${_kind(value)}');
    }
    return _guard(
      () => [
        for (final item in value)
          if (item is Map<String, dynamic>)
            fromJson(item)
          else
            throw _decodeError(
              'Expected a JSON object in the array, got ${_kind(item)}',
            ),
      ],
    );
  }

  T _guard<T>(T Function() convert) {
    try {
      return convert();
    } on RestDecodeException {
      rethrow;
    } on FormatException catch (error) {
      throw _decodeError(error.message, error);
      // A cast in a fromJson function fails with a TypeError when the server
      // sends an unexpected structure; report it like invalid JSON.
      // ignore: avoid_catching_errors
    } on TypeError catch (error) {
      throw _decodeError('Unexpected structure: $error', error);
    }
  }

  RestDecodeException _decodeError(String message, [Object? cause]) =>
      RestDecodeException(
        request,
        message: message,
        statusCode: statusCode,
        cause: cause,
      );

  static String _kind(Object? value) => switch (value) {
    null => 'null',
    Map() => 'object',
    List() => 'array',
    String() => 'string',
    num() => 'number',
    bool() => 'boolean',
    _ => value.runtimeType.toString(),
  };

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

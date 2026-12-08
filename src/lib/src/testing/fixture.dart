import 'dart:convert';

import 'package:http/http.dart' as http;

/// A recorded request/response pair used by `FixtureClient`.
///
/// JSON layout (one file per fixture):
///
/// ```json
/// {
///   "request": {"method": "GET", "path": "/api/version", "query": {"a": "1"}},
///   "response": {"status": 200, "headers": {}, "body": {"api": "0.1"}}
/// }
/// ```
///
/// `body` may be any JSON value (sent as JSON) or a string (sent as is).
final class Fixture {
  /// Creates a fixture.
  const new({
    required this.method,
    required this.path,
    this.query = const {},
    this.status = 200,
    this.headers = const {},
    this.body,
    this.name,
  });

  /// Reads a fixture written by [toJson].
  factory fromJson(Map<String, dynamic> json, {String? name}) {
    final request = json['request'] as Map<String, dynamic>;
    final response = json['response'] as Map<String, dynamic>? ?? const {};
    return Fixture(
      name: name,
      method: (request['method'] as String? ?? 'GET').toUpperCase(),
      path: request['path'] as String,
      query: {
        for (final e
            in (request['query'] as Map<String, dynamic>? ?? {}).entries)
          e.key: '${e.value}',
      },
      status: response['status'] as int? ?? 200,
      headers: {
        for (final e
            in (response['headers'] as Map<String, dynamic>? ?? {}).entries)
          e.key.toLowerCase(): '${e.value}',
      },
      body: response['body'],
    );
  }

  /// Name for messages, for example the file name.
  final String? name;

  /// HTTP method in upper case.
  final String method;

  /// Path that must match exactly (without query).
  final String path;

  /// Query parameters that must be present with these values; other
  /// parameters of the request are ignored.
  final Map<String, String> query;

  /// Response status code.
  final int status;

  /// Response headers.
  final Map<String, String> headers;

  /// Response body: a string is sent as is, any other value as JSON.
  final Object? body;

  /// Whether this fixture answers [request].
  bool matches(http.BaseRequest request) {
    if (request.method.toUpperCase() != method) return false;
    if (request.url.path != path) return false;
    final actual = request.url.queryParameters;
    return query.entries.every((e) => actual[e.key] == e.value);
  }

  /// Builds the response for [request].
  http.StreamedResponse respond(http.BaseRequest request) {
    final value = body;
    final isText = value is String;
    final bytes = value == null
        ? <int>[]
        : utf8.encode(isText ? value : jsonEncode(value));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      request: request,
      contentLength: bytes.length,
      headers: {
        if (value != null && !isText)
          'content-type': 'application/json; charset=utf-8',
        ...headers,
      },
    );
  }

  /// JSON as described in the class documentation.
  Map<String, dynamic> toJson() => {
    'request': {
      'method': method,
      'path': path,
      if (query.isNotEmpty) 'query': query,
    },
    'response': {
      'status': status,
      if (headers.isNotEmpty) 'headers': headers,
      if (body != null) 'body': body,
    },
  };

  @override
  String toString() => 'Fixture(${name ?? '$method $path'})';
}

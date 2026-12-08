import 'dart:convert';
import 'dart:io';

import 'package:ar_rest_api_client/src/testing/fixture.dart';
import 'package:http/http.dart' as http;

/// Wraps a real [http.Client] and records anonymised [Fixture]s, for
/// example to capture responses of a print server once.
///
/// Secrets are removed before a fixture is stored: headers and query
/// parameters named in [secretNames] are dropped (case-insensitive), and
/// the host of the server is replaced with [hostAlias] in response bodies.
/// Check recorded files before committing them anyway.
class RecordingClient extends http.BaseClient {
  /// Records requests sent through [inner].
  new(
    this.inner, {
    this.hostAlias = 'printer.local',
    Set<String> secretNames = defaultSecretNames,
    this.redactBody,
  }) : secretNames = {for (final n in secretNames) n.toLowerCase()};

  /// Header and query names removed by default.
  static const defaultSecretNames = {
    'authorization',
    'cookie',
    'set-cookie',
    'x-api-key',
    'apikey',
    'api_key',
    'token',
    'access_token',
    'refresh_token',
    'password',
    'sess',
  };

  /// The real client.
  final http.Client inner;

  /// Replacement for the server's host name in response bodies.
  final String hostAlias;

  /// Lower-case header and query parameter names that are never recorded.
  final Set<String> secretNames;

  /// Optional extra anonymisation of decoded response bodies.
  final Object? Function(Object? body)? redactBody;

  /// Fixtures recorded so far.
  final List<Fixture> recorded = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await inner.send(request);
    final bytes = await response.stream.toBytes();
    recorded.add(_fixture(request, response, bytes));
    return http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      request: request,
      headers: response.headers,
      contentLength: bytes.length,
      reasonPhrase: response.reasonPhrase,
    );
  }

  Fixture _fixture(
    http.BaseRequest request,
    http.StreamedResponse response,
    List<int> bytes,
  ) {
    final host = request.url.host;
    var text = utf8.decode(bytes, allowMalformed: true);
    if (host.isNotEmpty) text = text.replaceAll(host, hostAlias);
    Object? body = text.isEmpty ? null : text;
    final contentType = response.headers['content-type'] ?? '';
    if (text.isNotEmpty && contentType.contains('json')) {
      try {
        body = jsonDecode(text);
      } on FormatException {
        body = text;
      }
    }
    if (redactBody != null) body = redactBody!(body);
    return Fixture(
      method: request.method.toUpperCase(),
      path: request.url.path,
      query: {
        for (final e in request.url.queryParameters.entries)
          if (!secretNames.contains(e.key.toLowerCase())) e.key: e.value,
      },
      status: response.statusCode,
      headers: {
        for (final e in response.headers.entries)
          if (!secretNames.contains(e.key.toLowerCase()) &&
              e.key.toLowerCase() != 'content-length' &&
              e.key.toLowerCase() != 'date')
            e.key.toLowerCase(): e.value,
      },
      body: body,
    );
  }

  /// Writes every recorded fixture as pretty JSON into [directory], named
  /// `<index>_<method>_<path>.json`. VM only.
  void writeTo(String directory) {
    Directory(directory).createSync(recursive: true);
    const encoder = JsonEncoder.withIndent('  ');
    for (final (index, fixture) in recorded.indexed) {
      final slug = fixture.path
          .replaceAll(RegExp('[^A-Za-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_|_$'), '');
      final name =
          '${(index + 1).toString().padLeft(3, '0')}_'
          '${fixture.method.toLowerCase()}_$slug.json';
      File('$directory/$name')
          .writeAsStringSync('${encoder.convert(fixture.toJson())}\n');
    }
  }

  @override
  void close() => inner.close();
}

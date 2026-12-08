import 'dart:convert';
import 'dart:io';

import 'package:ar_rest_api_client/src/testing/fixture.dart';
import 'package:http/http.dart' as http;

/// An [http.Client] that answers requests from [Fixture]s.
///
/// Pass it as `httpClient` to a `RestApiClient` in tests. The first fixture
/// that matches a request answers it; requests without a match are recorded
/// in [unmatched] and answered with `404` (or throw, see
/// [throwOnUnmatched]).
class FixtureClient extends http.BaseClient {
  /// Creates a client for [fixtures].
  new(Iterable<Fixture> fixtures, {this.throwOnUnmatched = false})
    : fixtures = List.unmodifiable(fixtures);

  /// Loads every `*.json` file below [directory] (recursively, sorted by
  /// path) as a [Fixture]. VM only.
  factory fromDirectory(String directory, {bool throwOnUnmatched = false}) {
    final files =
        Directory(directory)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.json'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    return FixtureClient([
      for (final file in files)
        Fixture.fromJson(
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
          name: file.path,
        ),
    ], throwOnUnmatched: throwOnUnmatched);
  }

  /// The fixtures in matching order.
  final List<Fixture> fixtures;

  /// Whether unmatched requests throw a [StateError] instead of a `404`.
  final bool throwOnUnmatched;

  /// All requests received, in order.
  final List<http.BaseRequest> requests = [];

  /// Requests no fixture matched.
  final List<http.BaseRequest> unmatched = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    for (final fixture in fixtures) {
      if (fixture.matches(request)) return fixture.respond(request);
    }
    unmatched.add(request);
    final message = 'No fixture for ${request.method} ${request.url.path}';
    if (throwOnUnmatched) throw StateError(message);
    return http.StreamedResponse(
      Stream.value(utf8.encode(message)),
      404,
      request: request,
    );
  }
}

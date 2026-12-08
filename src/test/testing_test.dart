import 'dart:convert';
import 'dart:io';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:ar_rest_api_client/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('FixtureClient', () {
    test('answers from a directory of fixtures', () async {
      final fixtures = FixtureClient.fromDirectory('test/fixtures/sample');
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: fixtures,
      );
      final version = await api.get('/api/version');
      expect(version.json, {'api': '0.1', 'server': '1.10.2'});
      expect(version.contentType, startsWith('application/json'));

      final files = await api.get(
        '/api/files',
        query: {'recursive': true, 'extra': 1},
      );
      expect(files.decodeObject((j) => (j['files'] as List).length), 1);
      expect(files.headers['x-server'], 'fixture');
      expect(fixtures.requests, hasLength(2));
      expect(fixtures.unmatched, isEmpty);
    });

    test('query parameters of a fixture must match', () async {
      final fixtures = FixtureClient.fromDirectory('test/fixtures/sample');
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: fixtures,
      );
      final response = await api.get('/api/files');
      expect(response.statusCode, 404);
      expect(response.body, contains('No fixture for GET /api/files'));
      expect(fixtures.unmatched.single.url.path, '/api/files');
    });

    test('can throw for unmatched requests', () async {
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: FixtureClient(const [], throwOnUnmatched: true),
      );
      await expectLater(api.get('/x'), throwsStateError);
    });

    test('matches method and sends string bodies unchanged', () async {
      final fixtures = FixtureClient(const [
        Fixture(method: 'POST', path: '/login', status: 204),
        Fixture(method: 'GET', path: '/login', body: 'plain text'),
      ]);
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: fixtures,
      );
      expect((await api.post('/login')).statusCode, 204);
      final text = await api.get('/login');
      expect(text.body, 'plain text');
      expect(text.contentType, isNull);
    });
  });

  group('RecordingClient', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('fixtures'));
    tearDown(() => temp.deleteSync(recursive: true));

    test('records anonymised fixtures that replay the same', () async {
      final server = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'url': 'http://10.0.0.5:7125/server/files/a.gcode',
            'token': 'kept-unless-redacted',
          }),
          200,
          headers: {
            'content-type': 'application/json',
            'set-cookie': 'session=secret',
            'date': 'Tue, 08 Dec 2026 07:00:00 GMT',
          },
        ),
      );
      final recorder = RecordingClient(
        server,
        redactBody: (body) => {
          ...(body! as Map<String, dynamic>),
          'token': 'redacted',
        },
      );
      final api = RestApiClient(
        baseUri: Uri.parse('http://10.0.0.5:7125'),
        httpClient: recorder,
        auth: const ApiKeyAuth.query('secret-key'),
      );
      final live = await api.get(
        '/server/files/metadata',
        query: {'filename': 'a.gcode'},
      );
      expect(live.json, isA<Map<String, dynamic>>());

      final fixture = recorder.recorded.single;
      final json = jsonEncode(fixture.toJson());
      expect(json, isNot(contains('secret')));
      expect(json, isNot(contains('10.0.0.5')));
      expect(fixture.query, {'filename': 'a.gcode'});
      expect(fixture.headers.keys, ['content-type']);
      expect(fixture.body, {
        'url': 'http://printer.local:7125/server/files/a.gcode',
        'token': 'redacted',
      });

      recorder.writeTo(temp.path);
      final files = temp.listSync().map((f) => f.uri.pathSegments.last);
      expect(files, ['001_get_server_files_metadata.json']);

      final replay = RestApiClient(
        baseUri: Uri.parse('http://printer.local:7125'),
        httpClient: FixtureClient.fromDirectory(temp.path),
      );
      final again = await replay.get(
        '/server/files/metadata',
        query: {'filename': 'a.gcode'},
      );
      expect(again.json, fixture.body);
    });
  });
}

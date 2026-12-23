import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

class _RecordingHook extends RestHook {
  final events = <String>[];

  @override
  void onRequest(RestRequest request) => events.add('request ${request.uri}');

  @override
  void onResponse(RestResponse response, Duration elapsed) =>
      events.add('response ${response.statusCode}');

  @override
  void onError(RestRequest request, Object error, StackTrace stackTrace) =>
      events.add('error ${error.runtimeType}');
}

void main() {
  late List<http.Request> requests;

  RestApiClient client(
    String base, {
    http.Response Function(http.Request request)? respond,
    Map<String, String> defaultHeaders = const {},
    List<RestHook> hooks = const [],
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return RestApiClient(
      baseUri: Uri.parse(base),
      defaultHeaders: defaultHeaders,
      hooks: hooks,
      timeout: timeout,
      httpClient: MockClient((request) async {
        requests.add(request);
        return respond?.call(request) ?? http.Response('', 204);
      }),
    );
  }

  group('maxResponseBytes', () {
    late bool stopped;
    late int sent;

    RestApiClient endless({int? limit = 1000, int chunks = 1 << 20}) {
      stopped = false;
      sent = 0;
      Stream<List<int>> body() async* {
        try {
          for (; sent < chunks; sent++) {
            yield Uint8List(100);
          }
        } finally {
          stopped = true;
        }
      }

      return RestApiClient(
        baseUri: Uri.parse('https://api.example'),
        maxResponseBytes: limit,
        retry: RetryPolicy(baseDelay: Duration.zero),
        httpClient: MockClient.streaming(
          (_, _) async => http.StreamedResponse(body(), 200),
        ),
      );
    }

    test('stops a larger body and does not repeat the request', () async {
      final api = endless();
      await expectLater(
        api.get('/x'),
        throwsA(
          isA<RestBadResponseException>()
              .having((e) => e.statusCode, 'statusCode', 200)
              .having((e) => '$e', 'text', contains('1000 bytes')),
        ),
      );
      expect(stopped, isTrue);
      expect(sent, 10);
    });

    test('reads a body of exactly the limit', () async {
      final response = await endless(chunks: 10).get('/x');
      expect(response.bodyBytes, hasLength(1000));
    });

    test('null and downloads are not limited', () async {
      final free = await endless(limit: null, chunks: 20).get('/x');
      expect(free.bodyBytes, hasLength(2000));
      final file = await endless(chunks: 20).download('/x');
      expect(file.bodyBytes, hasLength(2000));
    });

    test('a server that answers too much is online', () async {
      expect(await endless().checkOnline(), isTrue);
    });
  });

  group('resolve', () {
    final api = RestApiClient(baseUri: Uri.parse('https://api.example/v1/'));

    test('appends paths with and without leading slash', () {
      expect(
        api.resolve('contacts').toString(),
        'https://api.example/v1/contacts',
      );
      expect(
        api.resolve('/contacts/42').toString(),
        'https://api.example/v1/contacts/42',
      );
    });

    test('keeps absolute URIs', () {
      expect(
        api.resolve('https://other.example/x?y=1').toString(),
        'https://other.example/x?y=1',
      );
    });

    test('merges query parameters, repeats lists and skips nulls', () {
      final uri =
          RestApiClient(baseUri: Uri.parse('http://printer.local:7125?token=a'))
              .resolve('/server/files/list?root=gcodes', {
                'limit': 10,
                'ids': ['1', '2'],
                'since': null,
                'flag': true,
              });
      expect(uri.path, '/server/files/list');
      expect(uri.queryParametersAll, {
        'token': ['a'],
        'root': ['gcodes'],
        'limit': ['10'],
        'ids': ['1', '2'],
        'flag': ['true'],
      });
    });
  });

  group('requests', () {
    test('GET sends default and request headers in lower case', () async {
      final api = client(
        'http://host/api',
        defaultHeaders: {'X-Api-Key': 'secret', 'Accept': 'text/plain'},
      );
      await api.get('version', headers: {'Accept': 'application/json'});
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.toString(), 'http://host/api/version');
      expect(request.headers['x-api-key'], 'secret');
      expect(request.headers['accept'], 'application/json');
      expect(request.headers['user-agent'], startsWith('ar_rest_api_client/'));
    });

    test('POST encodes a JSON body', () async {
      final api = client('https://api.example/v1');
      await api.post('contacts', body: const RestBody.json({'name': 'Ada'}));
      final request = requests.single;
      expect(request.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(request.body), {'name': 'Ada'});
    });

    test('PUT, PATCH and DELETE use their verbs', () async {
      final api = client('https://api.example');
      await api.put('a', body: const RestBody.text('x'));
      await api.patch('b');
      await api.delete('c');
      expect(requests.map((r) => r.method), ['PUT', 'PATCH', 'DELETE']);
      expect(requests.first.body, 'x');
    });

    test('form bodies are URL encoded', () async {
      final api = client('https://api.example');
      await api.post(
        'login',
        body: const RestBody.form({'user': 'a b', 'pass': 'p&q'}),
      );
      expect(
        requests.single.headers['content-type'],
        startsWith('application/x-www-form-urlencoded'),
      );
      expect(requests.single.body, 'user=a+b&pass=p%26q');
    });

    test('returns non-success responses without throwing', () async {
      final api = client(
        'https://api.example',
        respond: (_) => http.Response('{"message":"nope"}', 404),
      );
      final response = await api.get('missing');
      expect(response.isSuccess, isFalse);
      expect(response.statusCode, 404);
      expect(response.json, {'message': 'nope'});
    });

    test('throws a RestTimeoutException after the timeout', () async {
      final api = RestApiClient(
        baseUri: Uri.parse('https://api.example'),
        timeout: const Duration(milliseconds: 20),
        httpClient: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response('', 200);
        }),
      );
      await expectLater(api.get('slow'), throwsA(isA<RestTimeoutException>()));
    });

    test('close does not close an injected client but blocks requests', () {
      final api = client('https://api.example')..close();
      expect(() => api.get('x'), throwsStateError);
    });
  });

  group('responses', () {
    test('decode JSON objects and lists', () async {
      final api = client(
        'https://api.example',
        respond: (request) => request.url.path == '/one'
            ? http.Response('{"id":1}', 200)
            : http.Response('[{"id":1},{"id":2}]', 200),
      );
      final one = await api.get('one');
      expect(one.decodeObject((json) => json['id']), 1);
      final many = await api.get('many');
      expect(many.decodeList((json) => json['id']), [1, 2]);
      expect(
        () => one.decodeList((json) => json),
        throwsA(isA<RestDecodeException>()),
      );
      expect(
        () => many.decodeObject((json) => json),
        throwsA(isA<RestDecodeException>()),
      );
    });

    test('empty bodies decode to null', () async {
      final api = client('https://api.example');
      expect((await api.get('empty')).json, isNull);
    });

    test('request toString leaves out query parameters', () async {
      final api = client('https://api.example');
      final response = await api.get('x', query: {'apikey': 'secret'});
      expect(response.request.toString(), isNot(contains('secret')));
      expect(response.toString(), isNot(contains('secret')));
    });
  });

  group('upload and download', () {
    test('upload sends multipart form data', () async {
      final api = client('http://printer.local');
      await api.upload(
        '/api/files/local',
        files: [
          RestFile.bytes(
            'file',
            Uint8List.fromList(utf8.encode('G28')),
            filename: 'part.gcode',
          ),
        ],
        fields: {'select': 'false'},
      );
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.headers['content-type'],
        startsWith('multipart/form-data; boundary='),
      );
      expect(request.body, contains('filename="part.gcode"'));
      expect(request.body, contains('G28'));
      expect(request.body, contains('name="select"'));
    });

    test('download collects bytes and reports progress', () async {
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient.streaming((request, _) async {
          return http.StreamedResponse(
            Stream.fromIterable([
              [1, 2],
              [3],
            ]),
            200,
            contentLength: 3,
          );
        }),
      );
      final progress = <(int, int?)>[];
      final response = await api.download(
        'file.bin',
        onProgress: (received, total) => progress.add((received, total)),
      );
      expect(response.bodyBytes, [1, 2, 3]);
      expect(progress, [(2, 3), (3, 3)]);
    });

    test('openStream exposes the body as a stream', () async {
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient.streaming(
          (request, _) async =>
              http.StreamedResponse(Stream.value(utf8.encode('abc')), 200),
        ),
      );
      final response = await api.openStream('big');
      expect(response.isSuccess, isTrue);
      expect(
        utf8.decode(await http.ByteStream(response.stream).toBytes()),
        'abc',
      );
    });
  });

  group('hooks', () {
    test('see requests, responses and errors', () async {
      final hook = _RecordingHook();
      final ok = client('https://api.example', hooks: [hook]);
      await ok.get('a');
      final failing = RestApiClient(
        baseUri: Uri.parse('https://api.example'),
        hooks: [hook],
        httpClient: MockClient((_) => throw http.ClientException('down')),
      );
      await expectLater(
        failing.get('b'),
        throwsA(isA<RestUnreachableException>()),
      );
      expect(hook.events, [
        'request https://api.example/a',
        'response 204',
        'request https://api.example/b',
        'error RestUnreachableException',
      ]);
    });
  });

  test('RestMethod knows which methods are idempotent', () {
    expect(RestMethod.values.where((m) => m.isIdempotent), [
      RestMethod.get,
      RestMethod.put,
      RestMethod.delete,
      RestMethod.head,
    ]);
  });
}

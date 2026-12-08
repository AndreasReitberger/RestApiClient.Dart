import 'dart:convert';
import 'dart:typed_data';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late List<http.Request> requests;

  RestApiClient client(
    RestAuth auth, {
    http.Response Function(http.Request request, int index)? respond,
  }) {
    requests = [];
    return RestApiClient(
      baseUri: Uri.parse('http://printer.local'),
      auth: auth,
      httpClient: MockClient((request) async {
        requests.add(request);
        return respond?.call(request, requests.length - 1) ??
            http.Response('{}', 200);
      }),
    );
  }

  test('API key as header', () async {
    await client(const ApiKeyAuth.header('k1')).get('/api/version');
    expect(requests.single.headers['x-api-key'], 'k1');
    expect(requests.single.url.query, isEmpty);
  });

  test('API key as query parameter keeps other parameters', () async {
    final response = await client(const ApiKeyAuth.query('k2'))
        .get('/printer/api/mk3', query: {'a': 'stateList'});
    expect(requests.single.url.queryParameters, {
      'a': 'stateList',
      'apikey': 'k2',
    });
    expect(response.request.toString(), isNot(contains('k2')));
  });

  test('bearer and basic set the authorization header', () async {
    await client(BearerAuth('t0k')).get('a');
    expect(requests.single.headers['authorization'], 'Bearer t0k');
    await client(const BasicAuth('user', 'pa:ss')).get('a');
    expect(
      requests.single.headers['authorization'],
      'Basic ${base64.encode(utf8.encode('user:pa:ss'))}',
    );
  });

  test('dynamic bearer sends no header without a token', () async {
    String? token;
    final api = client(BearerAuth.dynamic(() => token));
    await api.get('a');
    expect(requests.last.headers.containsKey('authorization'), isFalse);
    token = 'later';
    await api.get('b');
    expect(requests.last.headers['authorization'], 'Bearer later');
  });

  group('TokenRefreshAuth', () {
    test('refreshes once on 401 and repeats the request', () async {
      final saved = <AuthTokens?>[];
      var refreshes = 0;
      final auth = TokenRefreshAuth(
        tokens: const AuthTokens(accessToken: 'old', refreshToken: 'r1'),
        onTokensChanged: saved.add,
        onRefresh: (current) async {
          refreshes++;
          expect(current?.refreshToken, 'r1');
          return const AuthTokens(accessToken: 'new', refreshToken: 'r2');
        },
      );
      final api = client(
        auth,
        respond: (request, _) =>
            request.headers['authorization'] == 'Bearer new'
            ? http.Response('{"ok":true}', 200)
            : http.Response('', 401),
      );
      final response = await api.post(
        'server/files',
        body: const RestBody.json({'x': 1}),
      );
      expect(response.statusCode, 200);
      expect(requests, hasLength(2));
      expect(requests.last.body, '{"x":1}');
      expect(refreshes, 1);
      expect(saved.single?.accessToken, 'new');
    });

    test('concurrent 401 responses share one refresh', () async {
      var refreshes = 0;
      final auth = TokenRefreshAuth(
        tokens: const AuthTokens(accessToken: 'old'),
        onRefresh: (_) async {
          refreshes++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return const AuthTokens(accessToken: 'new');
        },
      );
      final api = client(
        auth,
        respond: (request, _) =>
            request.headers['authorization'] == 'Bearer new'
            ? http.Response('', 200)
            : http.Response('', 401),
      );
      final results = await Future.wait([api.get('a'), api.get('b')]);
      expect(results.map((r) => r.statusCode), [200, 200]);
      expect(refreshes, 1);
    });

    test('returns the 401 when the refresh fails', () async {
      final auth = TokenRefreshAuth(
        tokens: const AuthTokens(accessToken: 'old'),
        onRefresh: (_) async => null,
      );
      final api = client(auth, respond: (_, _) => http.Response('', 401));
      expect((await api.get('a')).statusCode, 401);
      expect(requests, hasLength(1));
      expect(auth.tokens, isNull);
    });

    test('supports a raw token header', () async {
      await client(
        TokenRefreshAuth(
          tokens: const AuthTokens(accessToken: 'abc'),
          onRefresh: (_) async => null,
          scheme: '',
          headerName: 'X-Token',
        ),
      ).get('a');
      expect(requests.single.headers['x-token'], 'abc');
    });

    test('does not repeat uploads of stream files', () async {
      var refreshes = 0;
      final api = client(
        TokenRefreshAuth(
          tokens: const AuthTokens(accessToken: 'old'),
          onRefresh: (_) async {
            refreshes++;
            return const AuthTokens(accessToken: 'new');
          },
        ),
        respond: (_, _) => http.Response('', 401),
      );
      final response = await api.upload(
        'upload',
        files: [
          RestFile.stream(
            'file',
            Stream.value([1, 2]),
            length: 2,
            filename: 'a.gcode',
          ),
        ],
      );
      expect(response.statusCode, 401);
      expect(refreshes, 0);
    });

    test('repeats uploads of in-memory files', () async {
      final api = client(
        TokenRefreshAuth(
          tokens: const AuthTokens(accessToken: 'old'),
          onRefresh: (_) async => const AuthTokens(accessToken: 'new'),
        ),
        respond: (request, _) =>
            request.headers['authorization'] == 'Bearer new'
            ? http.Response('', 201)
            : http.Response('', 401),
      );
      final response = await api.upload(
        'upload',
        files: [
          RestFile.bytes(
            'file',
            Uint8List.fromList([1, 2]),
            filename: 'a.gcode',
          ),
        ],
      );
      expect(response.statusCode, 201);
      expect(requests, hasLength(2));
    });
  });

  group('SessionCookieAuth', () {
    test('captures cookies and sends them back', () async {
      final auth = SessionCookieAuth();
      final api = client(
        auth,
        respond: (_, index) => index == 0
            ? http.Response(
                '',
                200,
                headers: {
                  'set-cookie': [
                    'session=abc; Path=/; Expires=Wed, 01 Jan 2031 00:00:00 GMT',
                    'lang=de; Path=/',
                  ].join(','),
                },
              )
            : http.Response('', 200),
      );
      await api.post('login');
      expect(auth.cookies, {'session': 'abc', 'lang': 'de'});
      await api.get('printer/list', headers: {'Cookie': 'a=1'});
      expect(requests.last.headers['cookie'], 'a=1; session=abc; lang=de');
    });

    test('drops cookies the server clears', () async {
      final auth = SessionCookieAuth(cookies: {'session': 'abc'});
      await client(
        auth,
        respond: (_, _) => http.Response(
          '',
          200,
          headers: {'set-cookie': 'session=; Max-Age=0'},
        ),
      ).post('logout');
      expect(auth.cookies, isEmpty);
    });
  });

  test('CombinedAuth applies all auths', () async {
    await client(
      CombinedAuth([
        const ApiKeyAuth.header('k'),
        SessionCookieAuth(cookies: {'s': '1'}),
      ]),
    ).get('a');
    expect(requests.single.headers['x-api-key'], 'k');
    expect(requests.single.headers['cookie'], 's=1');
  });

  test('auths and tokens never print secrets', () {
    final values = [
      const ApiKeyAuth.header('secret-key'),
      const BasicAuth('u', 'secret-pass'),
      BearerAuth('secret-token'),
      const AuthTokens(accessToken: 'secret-a', refreshToken: 'secret-r'),
    ];
    for (final value in values) {
      expect('$value', isNot(contains('secret')));
    }
  });

  test('auth can be replaced after login', () async {
    final api = client(const ApiKeyAuth.header('first'));
    await api.get('a');
    api.auth = const ApiKeyAuth.header('second');
    await api.get('b');
    expect(requests.map((r) => r.headers['x-api-key']), ['first', 'second']);
  });
}

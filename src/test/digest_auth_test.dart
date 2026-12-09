import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('authorizationFor', () {
    test('RFC 2617 example (MD5, qop=auth)', () {
      final challenge = DigestChallenge.tryParse(
        'Digest realm="testrealm@host.com", qop="auth,auth-int", '
        'nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", '
        'opaque="5ccc069c403ebaf9f0171e9517f40e41"',
      )!;
      final header = DigestAuth('Mufasa', 'Circle Of Life').authorizationFor(
        challenge,
        method: 'GET',
        uri: Uri.parse('http://host.com/dir/index.html'),
        nonceCount: 1,
        cnonce: '0a4f113b',
      );
      expect(header, contains('response="6629fae49393a05397450978507c4ef1"'));
      expect(header, contains('qop=auth, nc=00000001, cnonce="0a4f113b"'));
      expect(header, contains('opaque="5ccc069c403ebaf9f0171e9517f40e41"'));
      expect(header, contains('uri="/dir/index.html"'));
    });

    for (final (algorithm, expected) in [
      ('MD5', '8ca523f5e9506fed4657c9700eebdbec'),
      (
        'SHA-256',
        '753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1',
      ),
    ]) {
      test('RFC 7616 example ($algorithm)', () {
        final challenge = DigestChallenge.tryParse(
          'Digest realm="http-auth@example.org", qop="auth, auth-int", '
          'algorithm=$algorithm, '
          'nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v", '
          'opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS"',
        )!;
        final header = DigestAuth('Mufasa', 'Circle of Life').authorizationFor(
          challenge,
          method: 'GET',
          uri: Uri.parse('http://www.example.org/dir/index.html'),
          nonceCount: 1,
          cnonce: 'f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ',
        );
        expect(header, contains('response="$expected"'));
        expect(header, contains('algorithm=$algorithm'));
      });
    }

    test('without qop (RFC 2069) and with query', () {
      final challenge = DigestChallenge.tryParse(
        'Digest realm="Printer API", nonce="abc"',
      )!;
      final header = DigestAuth('maker', 'secret').authorizationFor(
        challenge,
        method: 'put',
        uri: Uri.parse('http://printer.local/api/v1/files/usb/a.gcode?x=1'),
        nonceCount: 3,
        cnonce: 'c',
      );
      expect(header, isNot(contains('qop=')));
      expect(header, isNot(contains('nc=')));
      expect(header, contains('uri="/api/v1/files/usb/a.gcode?x=1"'));
    });
  });

  group('DigestChallenge.tryParse', () {
    test('ignores other schemes and unsupported algorithms', () {
      final challenge = DigestChallenge.tryParse(
        r'Basic realm="x", Digest realm="r\"q", nonce=n1, stale=TRUE',
      )!;
      expect(challenge.realm, 'r"q');
      expect(challenge.nonce, 'n1');
      expect(challenge.stale, isTrue);
      expect(challenge.qop, isEmpty);
      expect(DigestChallenge.tryParse('Basic realm="x"'), isNull);
      expect(
        DigestChallenge.tryParse('Digest realm="r", nonce="n", algorithm=SHA1'),
        isNull,
      );
      expect(DigestChallenge.tryParse('Digest realm="r"'), isNull);
    });

    test('toString does not contain the nonce', () {
      final challenge = DigestChallenge.tryParse(
        'Digest realm="r", nonce="n0nce"',
      )!;
      expect(challenge.toString(), isNot(contains('n0nce')));
    });
  });

  group('with RestApiClient', () {
    late List<http.BaseRequest> requests;
    late String nonce;

    RestApiClient client(DigestAuth auth) {
      requests = [];
      nonce = 'n1';
      return RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        auth: auth,
        httpClient: MockClient.streaming((request, body) async {
          requests.add(request);
          final authorization = request.headers['authorization'];
          final valid =
              authorization != null &&
              authorization.contains('nonce="$nonce"') &&
              _verify(authorization, request);
          return http.StreamedResponse(
            Stream.value(valid ? [123, 125] : []),
            valid ? 200 : 401,
            headers: valid
                ? {}
                : {
                    'www-authenticate':
                        'Digest realm="Printer API", nonce="$nonce", '
                        'qop="auth"',
                  },
          );
        }),
      );
    }

    test('answers the challenge and reuses it with increasing nc', () async {
      final api = client(DigestAuth('maker', 'secret'));
      expect((await api.get('/api/v1/status')).statusCode, 200);
      expect(requests, hasLength(2));
      expect(requests.first.headers.containsKey('authorization'), isFalse);
      expect(requests[1].headers['authorization'], contains('nc=00000001'));

      expect((await api.post('/api/v1/job/1/pause')).statusCode, 200);
      expect(requests, hasLength(3));
      expect(requests[2].headers['authorization'], contains('nc=00000002'));
    });

    test('follows a new nonce', () async {
      final api = client(DigestAuth('maker', 'secret'));
      await api.get('/a');
      nonce = 'n2';
      expect((await api.get('/b')).statusCode, 200);
      expect(requests, hasLength(4));
      expect(requests.last.headers['authorization'], contains('nc=00000001'));
    });

    test('wrong password ends with 401, password never exposed', () async {
      final auth = DigestAuth('maker', 'wrong');
      final api = client(auth);
      final response = await api.get('/a');
      expect(response.statusCode, 401);
      expect(requests, hasLength(2));
      expect((await api.get('/b')).statusCode, 401);
      expect(requests, hasLength(3));
      expect(auth.toString(), isNot(contains('wrong')));
      expect(response.request.toString(), isNot(contains('wrong')));
    });

    test('streamed download answers the challenge', () async {
      final api = client(DigestAuth('maker', 'secret'));
      final response = await api.download('/file.gcode');
      expect(response.statusCode, 200);
      expect(requests, hasLength(2));
    });
  });
}

/// Server side check with the known password `secret`.
bool _verify(String authorization, http.BaseRequest request) {
  String value(String name) =>
      RegExp('$name="?([^",]+)"?').firstMatch(authorization)!.group(1)!;
  final challenge = DigestChallenge(
    realm: value('realm'),
    nonce: value('nonce'),
    qop: const ['auth'],
  );
  final expected = DigestAuth('maker', 'secret').authorizationFor(
    challenge,
    method: request.method,
    uri: request.url,
    nonceCount: int.parse(value('nc'), radix: 16),
    cnonce: value('cnonce'),
  );
  return expected.contains('response="${value('response')}"');
}

import 'dart:io';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  RestApiClient client(Future<http.Response> Function(http.Request) handler) =>
      RestApiClient(
        baseUri: Uri.parse('https://api.example/v1'),
        httpClient: MockClient(handler),
      );

  Future<RestException?> errorFor(
    int status, {
    String body = '',
    Map<String, String> headers = const {},
  }) async {
    final response = await client(
      (_) async => http.Response(body, status, headers: headers),
    ).get('contacts', query: {'apikey': 'secret'});
    return RestException.fromResponse(response);
  }

  group('fromResponse', () {
    test('returns null for 2xx', () async {
      expect(await errorFor(200), isNull);
      expect(await errorFor(204), isNull);
    });

    test('maps status codes to subtypes', () async {
      expect(await errorFor(401), isA<RestUnauthorizedException>());
      expect(await errorFor(403), isA<RestForbiddenException>());
      expect(await errorFor(404), isA<RestNotFoundException>());
      expect(await errorFor(409), isA<RestConflictException>());
      expect(
        await errorFor(412),
        isA<RestConflictException>().having((e) => e.statusCode, 'status', 412),
      );
      expect(await errorFor(500), isA<RestServerException>());
      expect(
        await errorFor(503),
        isA<RestServerException>().having((e) => e.statusCode, 'status', 503),
      );
      expect(
        await errorFor(400),
        isA<RestBadResponseException>().having(
          (e) => e.statusCode,
          'status',
          400,
        ),
      );
    });

    test('reads Retry-After for 429', () async {
      final error = await errorFor(429, headers: {'retry-after': '3'});
      expect(
        error,
        isA<RestRateLimitedException>().having(
          (e) => e.retryAfter,
          'retryAfter',
          const Duration(seconds: 3),
        ),
      );
    });

    test('message has method, path, status and body but no query', () async {
      final error = await errorFor(409, body: '{"message":"version mismatch"}');
      expect(
        error.toString(),
        'Conflict: GET https://api.example/v1/contacts -> 409 '
        '({"message":"version mismatch"})',
      );
      expect(error.toString(), isNot(contains('secret')));
    });

    test('shortens long bodies', () async {
      final error = await errorFor(500, body: 'x' * 1000);
      expect(error!.bodyExcerpt, hasLength(203));
    });
  });

  group('parseRetryAfter', () {
    test('seconds', () {
      expect(RestException.parseRetryAfter('120'), const Duration(minutes: 2));
      expect(RestException.parseRetryAfter(' 0 '), Duration.zero);
      expect(RestException.parseRetryAfter(null), isNull);
      expect(RestException.parseRetryAfter('soon'), isNull);
    });

    test('HTTP date', () {
      final now = DateTime.utc(2026, 12, 8, 7);
      expect(
        RestException.parseRetryAfter(
          'Tue, 08 Dec 2026 07:00:30 GMT',
          now: now,
        ),
        const Duration(seconds: 30),
      );
      expect(
        RestException.parseRetryAfter(
          'Tue, 08 Dec 2026 06:00:00 GMT',
          now: now,
        ),
        Duration.zero,
      );
    });
  });

  test('ensureSuccess returns 2xx responses and throws otherwise', () async {
    final ok = await client((_) async => http.Response('{}', 200)).get('a');
    expect(ok.ensureSuccess(), same(ok));
    final missing = await client((_) async => http.Response('', 404)).get('a');
    expect(missing.ensureSuccess, throwsA(isA<RestNotFoundException>()));
  });

  group('transport errors', () {
    test('ClientException becomes RestUnreachableException', () async {
      final api = client((_) => throw http.ClientException('refused'));
      await expectLater(
        api.get('a'),
        throwsA(
          isA<RestUnreachableException>().having(
            (e) => e.cause,
            'cause',
            isA<http.ClientException>(),
          ),
        ),
      );
    });

    test('SocketException becomes RestUnreachableException', () async {
      final api = client((_) => throw const SocketException('no route'));
      await expectLater(api.get('a'), throwsA(isA<RestUnreachableException>()));
    });

    test('programming errors are not hidden', () async {
      final api = client((_) => throw StateError('bug'));
      await expectLater(api.get('a'), throwsStateError);
    });

    test('download stream errors are mapped', () async {
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream<List<int>>.error(http.ClientException('reset')),
            200,
          ),
        ),
      );
      await expectLater(
        api.download('file.gcode'),
        throwsA(isA<RestUnreachableException>()),
      );
    });
  });

  group('decoding', () {
    test('invalid JSON throws RestDecodeException', () async {
      final response = await client((_) async => http.Response('<html>', 200))
          .get('a');
      expect(() => response.json, throwsA(isA<RestDecodeException>()));
    });

    test('type errors in fromJson become RestDecodeException', () async {
      final response = await client(
        (_) async => http.Response('{"id":"not a number"}', 200),
      ).get('a');
      expect(
        () => response.decodeObject((json) => json['id'] as int),
        throwsA(
          isA<RestDecodeException>().having(
            (e) => e.message,
            'message',
            contains('Unexpected structure'),
          ),
        ),
      );
    });
  });

  group('checkOnline', () {
    test('true for any response', () async {
      expect(
        await client((_) async => http.Response('', 401)).checkOnline(),
        isTrue,
      );
    });

    test('false when unreachable or too slow', () async {
      expect(
        await client((_) => throw http.ClientException('x')).checkOnline(),
        isFalse,
      );
      expect(
        await client((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          return http.Response('', 200);
        }).checkOnline(timeout: const Duration(milliseconds: 10)),
        isFalse,
      );
    });
  });
}

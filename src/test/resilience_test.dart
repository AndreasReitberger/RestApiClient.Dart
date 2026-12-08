import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

RetryPolicy fastRetry({int attempts = 3, bool nonIdempotent = false}) =>
    RetryPolicy(
      maxAttempts: attempts,
      baseDelay: const Duration(milliseconds: 1),
      maxDelay: const Duration(milliseconds: 50),
      retryNonIdempotent: nonIdempotent,
      jitter: 0,
    );

void main() {
  late int calls;

  RestApiClient client(
    FutureOr<http.Response> Function(int call) respond, {
    RetryPolicy? retry,
    RestRateLimiter? rateLimiter,
  }) {
    calls = 0;
    return RestApiClient(
      baseUri: Uri.parse('https://api.example'),
      retry: retry,
      rateLimiter: rateLimiter,
      timeout: const Duration(milliseconds: 200),
      httpClient: MockClient((_) async => await respond(++calls)),
    );
  }

  group('RetryPolicy', () {
    test('doubles the delay up to the maximum', () {
      final policy = RetryPolicy(
        baseDelay: const Duration(seconds: 1),
        maxDelay: const Duration(seconds: 5),
        jitter: 0,
      );
      expect(
        [for (var a = 1; a <= 4; a++) policy.delayFor(a).inSeconds],
        [1, 2, 4, 5],
      );
    });

    test('Retry-After wins but is capped', () {
      final policy = RetryPolicy(maxDelay: const Duration(seconds: 10));
      expect(
        policy.delayFor(1, retryAfter: const Duration(seconds: 3)),
        const Duration(seconds: 3),
      );
      expect(
        policy.delayFor(1, retryAfter: const Duration(minutes: 1)),
        const Duration(seconds: 10),
      );
    });

    test('jitter stays within the spread', () {
      final policy = RetryPolicy(
        baseDelay: const Duration(seconds: 1),
        random: Random(1),
      );
      for (var i = 0; i < 20; i++) {
        final ms = policy.delayFor(1).inMilliseconds;
        expect(ms, inInclusiveRange(800, 1200));
      }
    });

    test('only idempotent methods by default', () {
      final policy = RetryPolicy();
      expect(policy.allows(RestMethod.get), isTrue);
      expect(policy.allows(RestMethod.post), isFalse);
      expect(
        RetryPolicy(retryNonIdempotent: true).allows(RestMethod.post),
        isTrue,
      );
      expect(RetryPolicy.none.allows(RestMethod.get), isFalse);
    });
  });

  group('retries', () {
    test('no retries by default', () async {
      final api = client((_) => http.Response('', 503));
      expect((await api.get('a')).statusCode, 503);
      expect(calls, 1);
    });

    test('retries 503 until success', () async {
      final api = client(
        (call) => http.Response('', call < 3 ? 503 : 200),
        retry: fastRetry(),
      );
      expect((await api.get('a')).statusCode, 200);
      expect(calls, 3);
    });

    test('returns the last response when attempts are used up', () async {
      final api = client((_) => http.Response('', 429), retry: fastRetry());
      expect((await api.get('a')).statusCode, 429);
      expect(calls, 3);
    });

    test('does not retry other status codes', () async {
      final api = client((_) => http.Response('', 500), retry: fastRetry());
      expect((await api.get('a')).statusCode, 500);
      expect(calls, 1);
    });

    test('does not retry POST unless allowed', () async {
      final api = client((_) => http.Response('', 503), retry: fastRetry());
      await api.post('a');
      expect(calls, 1);
      final allowed = client(
        (call) => http.Response('', call < 2 ? 503 : 201),
        retry: fastRetry(nonIdempotent: true),
      );
      expect((await allowed.post('a')).statusCode, 201);
      expect(calls, 2);
    });

    test('honours Retry-After', () async {
      final watch = Stopwatch()..start();
      final api = client(
        (call) => call == 1
            ? http.Response('', 429, headers: {'retry-after': '0'})
            : http.Response('', 200),
        retry: RetryPolicy(baseDelay: const Duration(seconds: 10), jitter: 0),
      );
      expect((await api.get('a')).statusCode, 200);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('retries unreachable servers and timeouts, then throws', () async {
      final api = client(
        (call) => call == 1
            ? throw http.ClientException('refused')
            : Future.delayed(
                const Duration(seconds: 1),
                () => http.Response('', 200),
              ),
        retry: fastRetry(attempts: 2),
      );
      await expectLater(api.get('a'), throwsA(isA<RestTimeoutException>()));
      expect(calls, 2);
    });

    test('does not retry uploads of stream files', () async {
      final api = client((_) => http.Response('', 503), retry: fastRetry());
      await api.upload(
        'u',
        method: RestMethod.put,
        files: [
          RestFile.stream('f', Stream.value([1]), length: 1, filename: 'a'),
        ],
      );
      expect(calls, 1);
      await api.upload(
        'u',
        method: RestMethod.put,
        files: [
          RestFile.bytes('f', Uint8List.fromList([1]), filename: 'a'),
        ],
      );
      expect(calls, 1 + 3);
    });
  });

  group('TokenBucketRateLimiter', () {
    test('allows a burst, then spaces requests', () async {
      final limiter = TokenBucketRateLimiter(
        capacity: 2,
        refillAmount: 1,
        refillInterval: const Duration(milliseconds: 50),
      );
      final watch = Stopwatch()..start();
      final times = <int>[];
      await Future.wait([
        for (var i = 0; i < 4; i++)
          limiter.acquire().then((_) => times.add(watch.elapsedMilliseconds)),
      ]);
      times.sort();
      expect(times[1], lessThan(45));
      expect(times[2], greaterThanOrEqualTo(40));
      expect(times[3], greaterThanOrEqualTo(90));
    });

    test('perSecond creates a bucket for the given rate', () {
      final limiter = TokenBucketRateLimiter.perSecond(2);
      expect(limiter.capacity, 2);
      expect(limiter.refillAmount, 2);
      expect(limiter.refillInterval, const Duration(seconds: 1));
    });

    test('limits client requests and releases cancelled waiters', () async {
      final limiter = TokenBucketRateLimiter(
        capacity: 1,
        refillAmount: 1,
        refillInterval: const Duration(seconds: 10),
      );
      final api = client((_) => http.Response('', 200), rateLimiter: limiter);
      await api.get('first');
      final token = RestCancelToken();
      final waiting = api.get('second', cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(limiter.waiting, 1);
      token.cancel();
      await expectLater(waiting, throwsA(isA<RestCancelledException>()));
      expect(limiter.waiting, 0);
      expect(calls, 1);
    });
  });

  group('cancellation', () {
    test('cancels a running request', () async {
      final api = client(
        (_) => Future.delayed(
          const Duration(milliseconds: 100),
          () => http.Response('', 200),
        ),
      );
      final token = RestCancelToken();
      final future = api.get('slow', cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel();
      await expectLater(future, throwsA(isA<RestCancelledException>()));
    });

    test('a cancelled token fails new requests without sending', () async {
      final api = client((_) => http.Response('', 200));
      final token = RestCancelToken()..cancel();
      await expectLater(
        api.get('a', cancelToken: token),
        throwsA(isA<RestCancelledException>()),
      );
      expect(calls, 0);
    });

    test('cancels the wait between retries', () async {
      final api = client(
        (_) => http.Response('', 503),
        retry: RetryPolicy(baseDelay: const Duration(seconds: 5), jitter: 0),
      );
      final token = RestCancelToken();
      final future = api.get('a', cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      await expectLater(future, throwsA(isA<RestCancelledException>()));
      expect(calls, 1);
    });

    test('cancels a download in progress', () async {
      final controller = StreamController<List<int>>();
      final api = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient.streaming(
          (_, _) async => http.StreamedResponse(controller.stream, 200),
        ),
      );
      final token = RestCancelToken();
      final future = api.download('big.gcode', cancelToken: token);
      controller.add([1, 2, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel();
      await expectLater(future, throwsA(isA<RestCancelledException>()));
      await controller.close();
    });
  });
}

import 'dart:math';

import 'package:ar_rest_api_client/src/rest_exception.dart';
import 'package:ar_rest_api_client/src/rest_method.dart';

/// When and how often `RestApiClient` repeats a failed request.
///
/// Retries happen for timeouts, unreachable servers and the status codes in
/// [retryStatusCodes] (by default 429, 502, 503, 504). Non-idempotent
/// requests (`POST`, `PATCH`) are only repeated if [retryNonIdempotent] is
/// set, because the server may already have processed them. A
/// `Retry-After` header wins over the computed backoff (capped by
/// [maxDelay]).
final class RetryPolicy {
  /// Creates a policy.
  new({
    this.maxAttempts = 3,
    this.baseDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 30),
    this.retryStatusCodes = const {429, 502, 503, 504},
    this.retryNonIdempotent = false,
    this.jitter = 0.2,
    Random? random,
  }) : assert(maxAttempts >= 1, 'maxAttempts must be at least 1'),
       _random = random ?? Random();

  /// No retries.
  static final none = RetryPolicy(maxAttempts: 1);

  /// Total number of attempts including the first one.
  final int maxAttempts;

  /// Delay before the second attempt; doubled for every further attempt.
  final Duration baseDelay;

  /// Upper limit for a single delay.
  final Duration maxDelay;

  /// Status codes that are retried.
  final Set<int> retryStatusCodes;

  /// Whether `POST` and `PATCH` requests are retried too.
  final bool retryNonIdempotent;

  /// Random spread of each delay, `0.2` means +-20 %.
  final double jitter;

  final Random _random;

  /// Whether a request with [method] may be repeated at all.
  bool allows(RestMethod method) =>
      maxAttempts > 1 && (method.isIdempotent || retryNonIdempotent);

  /// Whether a response with [statusCode] should be retried.
  bool retriesStatus(int statusCode) => retryStatusCodes.contains(statusCode);

  /// Whether [error] should be retried (timeouts and unreachable servers).
  bool retriesError(RestException error) =>
      error is RestTimeoutException || error is RestUnreachableException;

  /// Delay before attempt number [attempt] + 1 (the first retry is
  /// `attempt == 1`), honouring [retryAfter] from the server.
  Duration delayFor(int attempt, {Duration? retryAfter}) {
    if (retryAfter != null) {
      return retryAfter > maxDelay ? maxDelay : retryAfter;
    }
    final exponential = baseDelay * pow(2, attempt - 1);
    final capped = exponential > maxDelay ? maxDelay : exponential;
    if (jitter <= 0) return capped;
    final factor = 1 + jitter * (_random.nextDouble() * 2 - 1);
    return capped * factor;
  }
}

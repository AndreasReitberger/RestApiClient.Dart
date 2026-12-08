import 'dart:async';
import 'dart:collection';

import 'package:ar_rest_api_client/src/rest_cancel_token.dart';

/// Limits how fast a `RestApiClient` sends requests.
abstract interface class RestRateLimiter {
  /// Completes with `true` when the next request may be sent, or with
  /// `false` if [cancelToken] is cancelled while waiting.
  Future<bool> acquire({RestCancelToken? cancelToken});
}

/// Token bucket: up to [capacity] requests at once, refilled by
/// [refillAmount] tokens every [refillInterval]. Requests that find no token
/// wait in order instead of failing.
///
/// The C# `TokenBucketRateLimiter` of `LexOfficeClient` corresponds to
/// `TokenBucketRateLimiter.perSecond(2)`.
final class TokenBucketRateLimiter implements RestRateLimiter {
  /// Creates a bucket that starts full.
  new({
    required this.capacity,
    required this.refillAmount,
    required this.refillInterval,
  }) : assert(capacity > 0, 'capacity must be positive'),
       assert(refillAmount > 0, 'refillAmount must be positive'),
       _tokens = capacity.toDouble();

  /// [requests] per second, with a burst of the same size.
  new perSecond(int requests)
    : this(
        capacity: requests,
        refillAmount: requests,
        refillInterval: const Duration(seconds: 1),
      );

  /// Maximum number of stored tokens (burst size).
  final int capacity;

  /// Tokens added every [refillInterval].
  final int refillAmount;

  /// Refill period.
  final Duration refillInterval;

  final _clock = Stopwatch()..start();
  final _waiting = Queue<_Waiter>();
  double _tokens;
  Duration _lastRefill = Duration.zero;
  Timer? _timer;

  /// Number of requests waiting for a token.
  int get waiting => _waiting.length;

  @override
  Future<bool> acquire({RestCancelToken? cancelToken}) {
    if (cancelToken?.isCancelled ?? false) return Future.syncValue(false);
    _refill();
    if (_waiting.isEmpty && _tokens >= 1) {
      _tokens -= 1;
      return Future.syncValue(true);
    }
    final waiter = _Waiter();
    _waiting.add(waiter);
    if (cancelToken != null) {
      unawaited(
        cancelToken.whenCancelled.then((_) {
          if (_waiting.remove(waiter)) waiter.completer.complete(false);
        }),
      );
    }
    _schedule();
    return waiter.completer.future;
  }

  void _refill() {
    final now = _clock.elapsed;
    final periods =
        (now - _lastRefill).inMicroseconds / refillInterval.inMicroseconds;
    if (periods <= 0) return;
    _tokens = (_tokens + periods * refillAmount).clamp(0, capacity.toDouble());
    _lastRefill = now;
  }

  void _schedule() {
    if (_timer != null || _waiting.isEmpty) return;
    final missing = 1 - _tokens;
    final wait = missing <= 0
        ? Duration.zero
        : refillInterval * (missing / refillAmount);
    _timer = Timer(wait, () {
      _timer = null;
      _refill();
      while (_waiting.isNotEmpty && _tokens >= 1) {
        _tokens -= 1;
        _waiting.removeFirst().completer.complete(true);
      }
      _schedule();
    });
  }
}

final class _Waiter {
  final completer = Completer<bool>();
}

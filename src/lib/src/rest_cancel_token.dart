import 'dart:async';

/// Cancels running or queued requests, see `RestApiClient`.
///
/// One token can be passed to several requests; cancelling it fails all of
/// them with a `RestCancelledException`.
final class RestCancelToken {
  final _cancelled = Completer<void>();

  /// Whether [cancel] was called.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _cancelled.future;

  /// Cancels all requests using this token. Calling it again does nothing.
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

import 'package:ar_rest_api_client/src/rest_request.dart';
import 'package:ar_rest_api_client/src/rest_response.dart';

/// Error of a REST call. Switch over the subtypes to map them to messages.
///
/// Messages contain the method, the URI without query parameters, the status
/// code and a short excerpt of the response body, never header values or
/// query parameters (which may hold secrets).
sealed class RestException implements Exception {
  const new({
    required this.request,
    this.statusCode,
    this.bodyExcerpt,
    this.cause,
  });

  /// Maps a non-2xx [response] to the matching exception.
  ///
  /// Returns `null` for 2xx responses.
  static RestException? fromResponse(RestResponse response) {
    if (response.isSuccess) return null;
    final request = response.request;
    final status = response.statusCode;
    final excerpt = _excerpt(response.body);
    return switch (status) {
      401 => RestUnauthorizedException(request, bodyExcerpt: excerpt),
      403 => RestForbiddenException(request, bodyExcerpt: excerpt),
      404 => RestNotFoundException(request, bodyExcerpt: excerpt),
      409 || 412 => RestConflictException(
        request,
        statusCode: status,
        bodyExcerpt: excerpt,
      ),
      429 => RestRateLimitedException(
        request,
        retryAfter: parseRetryAfter(response.headers['retry-after']),
        bodyExcerpt: excerpt,
      ),
      >= 500 => RestServerException(
        request,
        statusCode: status,
        bodyExcerpt: excerpt,
      ),
      _ => RestBadResponseException(
        request,
        statusCode: status,
        bodyExcerpt: excerpt,
      ),
    };
  }

  /// Parses a `Retry-After` header (seconds or HTTP date).
  ///
  /// [now] is used for dates and defaults to the current time.
  static Duration? parseRetryAfter(String? value, {DateTime? now}) {
    if (value == null) return null;
    final trimmed = value.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null) return Duration(seconds: seconds < 0 ? 0 : seconds);
    final date = _parseHttpDate(trimmed);
    if (date == null) return null;
    final delay = date.difference((now ?? DateTime.now()).toUtc());
    return delay.isNegative ? Duration.zero : delay;
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  // RFC 1123, for example `Wed, 21 Oct 2026 07:28:00 GMT`.
  static DateTime? _parseHttpDate(String value) {
    final match = RegExp(
      r'^\w{3}, (\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
    ).firstMatch(value);
    final month = _months[match?.group(2)?.toLowerCase()];
    if (match == null || month == null) return null;
    int part(int i) => int.parse(match.group(i)!);
    return DateTime.utc(part(3), month, part(1), part(4), part(5), part(6));
  }

  static String? _excerpt(String body) {
    final text = body.trim();
    if (text.isEmpty) return null;
    return text.length <= 200 ? text : '${text.substring(0, 200)}...';
  }

  /// The failed request.
  final RestRequest request;

  /// HTTP status code, if a response was received.
  final int? statusCode;

  /// Start of the response body (at most 200 characters), if any.
  final String? bodyExcerpt;

  /// Underlying error, for example a `ClientException`.
  final Object? cause;

  String get _label;

  @override
  String toString() {
    final uri = request.uri;
    final target = uri.hasScheme && uri.scheme.startsWith('http')
        ? '${uri.origin}${uri.path}'
        : uri.path;
    return [
      '$_label: ${request.method.verb} $target',
      if (statusCode != null) ' -> $statusCode',
      if (bodyExcerpt != null) ' ($bodyExcerpt)',
    ].join();
  }
}

/// The server could not be reached (offline, DNS, connection refused, TLS).
final class RestUnreachableException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {super.cause}) : super(request: request);

  @override
  String get _label => 'Unreachable';

  @override
  String toString() => cause == null
      ? super.toString()
      : '${super.toString()} [${cause.runtimeType}]';
}

/// The request was cancelled with a `RestCancelToken`.
final class RestCancelledException extends RestException {
  /// Creates the exception.
  const new(RestRequest request) : super(request: request);

  @override
  String get _label => 'Cancelled';
}

/// No complete response arrived within the timeout.
final class RestTimeoutException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {this.timeout}) : super(request: request);

  /// The timeout that passed.
  final Duration? timeout;

  @override
  String get _label => 'Timeout';
}

/// `401 Unauthorized`: credentials missing, wrong or expired.
final class RestUnauthorizedException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {super.bodyExcerpt})
    : super(request: request, statusCode: 401);

  @override
  String get _label => 'Unauthorized';
}

/// `403 Forbidden`: authenticated but not allowed.
final class RestForbiddenException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {super.bodyExcerpt})
    : super(request: request, statusCode: 403);

  @override
  String get _label => 'Forbidden';
}

/// `404 Not Found`.
final class RestNotFoundException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {super.bodyExcerpt})
    : super(request: request, statusCode: 404);

  @override
  String get _label => 'Not found';
}

/// `409 Conflict` or `412 Precondition Failed`, for example an outdated
/// version in optimistic locking.
final class RestConflictException extends RestException {
  /// Creates the exception.
  const new(
    RestRequest request, {
    int super.statusCode = 409,
    super.bodyExcerpt,
  }) : super(request: request);

  @override
  String get _label => 'Conflict';
}

/// `429 Too Many Requests`.
final class RestRateLimitedException extends RestException {
  /// Creates the exception.
  const new(RestRequest request, {this.retryAfter, super.bodyExcerpt})
    : super(request: request, statusCode: 429);

  /// How long to wait before the next request, if the server said so.
  final Duration? retryAfter;

  @override
  String get _label => 'Rate limited';
}

/// `5xx`: the server failed.
final class RestServerException extends RestException {
  /// Creates the exception.
  const new(
    RestRequest request, {
    required int super.statusCode,
    super.bodyExcerpt,
  }) : super(request: request);

  @override
  String get _label => 'Server error';
}

/// Any other unexpected status code.
final class RestBadResponseException extends RestException {
  /// Creates the exception.
  const new(
    RestRequest request, {
    required int super.statusCode,
    super.bodyExcerpt,
  }) : super(request: request);

  @override
  String get _label => 'Unexpected response';
}

/// The body could not be decoded (invalid JSON or unexpected structure).
final class RestDecodeException extends RestException {
  /// Creates the exception.
  const new(
    RestRequest request, {
    required this.message,
    super.statusCode,
    super.cause,
  }) : super(request: request);

  /// What did not match.
  final String message;

  @override
  String get _label => 'Invalid response';

  @override
  String toString() => '${super.toString()}: $message';
}

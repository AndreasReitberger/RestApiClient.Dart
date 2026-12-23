import 'dart:async';
import 'dart:typed_data';

import 'package:ar_rest_api_client/src/package_info.dart';
import 'package:ar_rest_api_client/src/rate_limiter.dart';
import 'package:ar_rest_api_client/src/rest_auth.dart';
import 'package:ar_rest_api_client/src/rest_body.dart';
import 'package:ar_rest_api_client/src/rest_cancel_token.dart';
import 'package:ar_rest_api_client/src/rest_exception.dart';
import 'package:ar_rest_api_client/src/rest_file.dart';
import 'package:ar_rest_api_client/src/rest_hook.dart';
import 'package:ar_rest_api_client/src/rest_method.dart';
import 'package:ar_rest_api_client/src/rest_request.dart';
import 'package:ar_rest_api_client/src/rest_response.dart';
import 'package:ar_rest_api_client/src/retry_policy.dart';
import 'package:http/http.dart' as http;

/// Reports download progress: [received] bytes of [total] (null if unknown).
typedef ProgressCallback = void Function(int received, int? total);

/// Sends HTTP requests relative to a [baseUri].
///
/// API clients hold an instance (composition) instead of extending it.
/// The underlying [http.Client] can be injected, for example a
/// `MockClient` in tests. A client passed in is not closed by [close].
class RestApiClient {
  /// Creates a client for [baseUri].
  ///
  /// [defaultHeaders] are sent with every request; request headers override
  /// them. [timeout] applies to each attempt until its body has been read
  /// (for [openStream] until the headers arrived). [maxResponseBytes] limits
  /// the bodies that [send] and [upload] hold in memory.
  new({
    required this.baseUri,
    http.Client? httpClient,
    Map<String, String> defaultHeaders = const {},
    this.timeout = const Duration(seconds: 30),
    String? userAgent,
    List<RestHook> hooks = const [],
    this.auth,
    RetryPolicy? retry,
    this.rateLimiter,
    this.maxResponseBytes = defaultMaxResponseBytes,
  }) : retry = retry ?? RetryPolicy.none,
       _http = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       defaultHeaders = Map.unmodifiable({
         'user-agent': userAgent ?? '$packageName/$packageVersion',
         'accept': 'application/json',
         for (final e in defaultHeaders.entries) e.key.toLowerCase(): e.value,
       }),
       hooks = List.unmodifiable(hooks);

  /// Default of [maxResponseBytes]: 64 MiB.
  static const int defaultMaxResponseBytes = 64 * 1024 * 1024;

  /// Largest response body in bytes that [send] and [upload] read, `null`
  /// for no limit.
  ///
  /// A larger body stops the transfer with a [RestBadResponseException], so
  /// a broken or malicious server cannot fill the memory. [download] and
  /// [openStream] are meant for large files and are not limited.
  final int? maxResponseBytes;

  /// Base URI that request paths are resolved against.
  final Uri baseUri;

  /// Headers sent with every request (lower case names).
  final Map<String, String> defaultHeaders;

  /// Default timeout per request.
  final Duration timeout;

  /// Observers for requests and responses.
  final List<RestHook> hooks;

  /// Authentication applied to every request, `null` for none.
  ///
  /// Can be replaced at any time, for example after a login. After a `401`
  /// response the client calls [RestAuth.refresh] and, if it returns `true`,
  /// sends the request once more (not for uploads of stream files).
  RestAuth? auth;

  /// When failed requests are repeated; [RetryPolicy.none] by default.
  final RetryPolicy retry;

  /// Limits the request rate, `null` for no limit. Retries wait for a token
  /// too.
  final RestRateLimiter? rateLimiter;

  final http.Client _http;
  final bool _ownsHttpClient;
  bool _closed = false;

  /// Builds the full URI for [path] and [query].
  ///
  /// [path] is appended to the path of [baseUri]; an absolute `http(s)` URI
  /// is used as it is. Query values may be strings, numbers, booleans or
  /// iterables of those (sent as repeated parameters); `null` values are
  /// left out.
  Uri resolve(String path, [Map<String, Object?>? query]) {
    final Uri target;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      target = Uri.parse(path);
    } else {
      final base = baseUri.path.endsWith('/')
          ? baseUri.path.substring(0, baseUri.path.length - 1)
          : baseUri.path;
      final relative = Uri.parse(path.startsWith('/') ? path : '/$path');
      target = baseUri.replace(
        path: '$base${relative.path}',
        query: _mergeQuery(baseUri.query, relative.query),
      );
    }
    if (query == null || query.isEmpty) return target;
    final parameters = <String, List<String>>{
      for (final e in target.queryParametersAll.entries) e.key: [...e.value],
    };
    for (final MapEntry(:key, :value) in query.entries) {
      if (value == null) continue;
      parameters[key] = value is Iterable
          ? [
              for (final v in value)
                if (v != null) '$v',
            ]
          : ['$value'];
    }
    return target.replace(queryParameters: parameters);
  }

  static String? _mergeQuery(String a, String b) {
    final parts = [a, b].where((q) => q.isNotEmpty);
    return parts.isEmpty ? null : parts.join('&');
  }

  /// Sends a `GET` request, see [send].
  Future<RestResponse> get(
    String path, {
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => send(
    RestMethod.get,
    path,
    query: query,
    headers: headers,
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Sends a `POST` request, see [send].
  Future<RestResponse> post(
    String path, {
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => send(
    RestMethod.post,
    path,
    body: body,
    query: query,
    headers: headers,
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Sends a `PUT` request, see [send].
  Future<RestResponse> put(
    String path, {
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => send(
    RestMethod.put,
    path,
    body: body,
    query: query,
    headers: headers,
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Sends a `PATCH` request, see [send].
  Future<RestResponse> patch(
    String path, {
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => send(
    RestMethod.patch,
    path,
    body: body,
    query: query,
    headers: headers,
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Sends a `DELETE` request, see [send].
  Future<RestResponse> delete(
    String path, {
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => send(
    RestMethod.delete,
    path,
    body: body,
    query: query,
    headers: headers,
    timeout: timeout,
    cancelToken: cancelToken,
  );

  /// Sends a request and reads the whole response body.
  ///
  /// Responses with any status code are returned; call
  /// [RestResponse.ensureSuccess] to turn non-2xx responses into a
  /// [RestException]. Throws a [RestTimeoutException] when [timeout] (or the
  /// client's default) passes, a [RestUnreachableException] when the server
  /// cannot be reached and a [RestCancelledException] when [cancelToken] is
  /// cancelled. A body larger than [maxResponseBytes] throws a
  /// [RestBadResponseException]. Failed attempts are repeated according to
  /// [retry]; after the last attempt its response is returned or its error
  /// thrown.
  Future<RestResponse> send(
    RestMethod method,
    String path, {
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => _execute(
    method,
    path,
    query,
    headers,
    body,
    timeout,
    cancelToken,
    (request) =>
        http.AbortableRequest(
            method.verb,
            request.uri,
            abortTrigger: cancelToken?.whenCancelled,
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = body?.encode() ?? Uint8List(0),
  );

  /// Uploads [files] and [fields] as `multipart/form-data`.
  ///
  /// Uploads with [RestFile.stream] files are sent only once (no retry, no
  /// repeat after a token refresh).
  Future<RestResponse> upload(
    String path, {
    required List<RestFile> files,
    Map<String, String> fields = const {},
    RestMethod method = RestMethod.post,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) => _execute(
    method,
    path,
    query,
    headers,
    null,
    timeout,
    cancelToken,
    (request) =>
        http.AbortableMultipartRequest(
            method.verb,
            request.uri,
            abortTrigger: cancelToken?.whenCancelled,
          )
          ..headers.addAll(request.headers)
          ..fields.addAll(fields)
          ..files.addAll([
            for (final f in files)
              http.MultipartFile(
                f.field,
                f.openRead(),
                f.length,
                filename: f.filename,
                contentType: http.MediaType.parse(f.contentType),
              ),
          ]),
    repeatable: files.every((f) => f.isRepeatable),
  );

  /// Downloads [path] into memory, reporting progress to [onProgress].
  ///
  /// Returns the response with the downloaded bytes in
  /// [RestResponse.bodyBytes]; check [RestResponse.isSuccess].
  Future<RestResponse> download(
    String path, {
    Map<String, Object?>? query,
    Map<String, String>? headers,
    ProgressCallback? onProgress,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) async {
    final started = Stopwatch()..start();
    final streamed = await openStream(
      path,
      query: query,
      headers: {'accept': '*/*', ...?headers},
      timeout: timeout,
      cancelToken: cancelToken,
    );
    final builder = BytesBuilder(copy: false);
    try {
      await _cancellable(streamed.request, cancelToken, () async {
        await for (final chunk in streamed.stream) {
          builder.add(chunk);
          onProgress?.call(builder.length, streamed.contentLength);
        }
      }());
    } on Object catch (error, stackTrace) {
      final mapped = _mapError(streamed.request, error, null);
      _notifyError(streamed.request, mapped, stackTrace);
      if (identical(mapped, error)) rethrow;
      Error.throwWithStackTrace(mapped, stackTrace);
    }
    final response = RestResponse(
      request: streamed.request,
      statusCode: streamed.statusCode,
      headers: streamed.headers,
      bodyBytes: builder.takeBytes(),
    );
    _notifyResponse(response, started.elapsed);
    return response;
  }

  /// Sends a request and returns the response with its body as a stream,
  /// for large downloads that should not be held in memory.
  ///
  /// The [timeout] only covers the time until the headers arrive. Streamed
  /// requests are not retried, except once after a token refresh.
  Future<RestStreamResponse> openStream(
    String path, {
    RestMethod method = RestMethod.get,
    RestBody? body,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    RestCancelToken? cancelToken,
  }) async {
    http.BaseRequest build(RestRequest request) =>
        http.AbortableRequest(
            method.verb,
            request.uri,
            abortTrigger: cancelToken?.whenCancelled,
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = body?.encode() ?? Uint8List(0);
    var request = await _prepare(method, path, query, headers, body);
    await _acquire(request, cancelToken);
    var streamed = await _sendRaw(
      request,
      build(request),
      timeout,
      cancelToken,
    );
    final auth = this.auth;
    if (streamed.statusCode == 401 && auth != null) {
      // Lets header based auths (Digest) read the challenge.
      auth.onResponse(
        RestResponse(
          request: request,
          statusCode: streamed.statusCode,
          headers: streamed.headers,
          bodyBytes: Uint8List(0),
        ),
      );
    }
    if (streamed.statusCode == 401 && auth != null && await auth.refresh()) {
      await streamed.stream.drain<void>();
      request = await _prepare(method, path, query, headers, body);
      await _acquire(request, cancelToken);
      streamed = await _sendRaw(request, build(request), timeout, cancelToken);
    }
    return RestStreamResponse(
      request: request,
      statusCode: streamed.statusCode,
      headers: streamed.headers,
      contentLength: streamed.contentLength,
      stream: streamed.stream,
    );
  }

  /// Whether the server answers at all (any status code counts).
  ///
  /// Sends a `GET` to [path] (default: the base URI) with a short [timeout]
  /// and without retries. Returns `false` if it is unreachable or times out.
  Future<bool> checkOnline({
    String path = '',
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      final request = await _prepare(RestMethod.get, path, null, null, null);
      await _sendAndRead(
        request,
        http.Request('GET', request.uri)..headers.addAll(request.headers),
        timeout,
        null,
      );
      return true;
    } on RestBadResponseException {
      // It answered, only with too much.
      return true;
    } on RestUnreachableException {
      return false;
    } on RestTimeoutException {
      return false;
    }
  }

  /// Closes the underlying HTTP client if this instance created it.
  ///
  /// The client must not be used afterwards.
  void close() {
    if (_closed) return;
    _closed = true;
    if (_ownsHttpClient) _http.close();
  }

  Future<RestResponse> _execute(
    RestMethod method,
    String path,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    RestBody? body,
    Duration? timeout,
    RestCancelToken? cancelToken,
    http.BaseRequest Function(RestRequest request) build, {
    bool repeatable = true,
  }) async {
    final retries = repeatable && retry.allows(method);
    var refreshed = false;
    for (var attempt = 1; ; attempt++) {
      final request = await _prepare(method, path, query, headers, body);
      await _acquire(request, cancelToken);
      final last = !retries || attempt >= retry.maxAttempts;
      final RestResponse response;
      try {
        response = await _sendAndRead(
          request,
          build(request),
          timeout,
          cancelToken,
        );
      } on RestException catch (error) {
        if (last || !retry.retriesError(error)) rethrow;
        await _wait(request, retry.delayFor(attempt), cancelToken);
        continue;
      }
      final auth = this.auth;
      if (response.statusCode == 401 &&
          auth != null &&
          repeatable &&
          !refreshed &&
          await auth.refresh()) {
        // The repeat after a refresh does not count as a retry.
        refreshed = true;
        attempt--;
        continue;
      }
      if (last || !retry.retriesStatus(response.statusCode)) return response;
      await _wait(
        request,
        retry.delayFor(
          attempt,
          retryAfter: RestException.parseRetryAfter(
            response.headers['retry-after'],
          ),
        ),
        cancelToken,
      );
    }
  }

  Future<void> _acquire(RestRequest request, RestCancelToken? token) async {
    if (token?.isCancelled ?? false) throw RestCancelledException(request);
    final limiter = rateLimiter;
    if (limiter == null) return;
    if (!await limiter.acquire(cancelToken: token)) {
      throw RestCancelledException(request);
    }
  }

  Future<void> _wait(
    RestRequest request,
    Duration delay,
    RestCancelToken? token,
  ) => _cancellable(request, token, Future<void>.delayed(delay));

  /// Completes with [future] or throws [RestCancelledException] as soon as
  /// [token] is cancelled.
  Future<T> _cancellable<T>(
    RestRequest request,
    RestCancelToken? token,
    Future<T> future,
  ) {
    if (token == null) return future;
    if (token.isCancelled) {
      future.ignore();
      return Future.error(RestCancelledException(request));
    }
    final result = Completer<T>();
    unawaited(
      future.then(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    unawaited(
      token.whenCancelled.then((_) {
        if (!result.isCompleted) {
          result.completeError(RestCancelledException(request));
        }
      }),
    );
    return result.future;
  }

  Future<RestRequest> _prepare(
    RestMethod method,
    String path,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    RestBody? body,
  ) async {
    if (_closed) throw StateError('RestApiClient was closed');
    final merged = <String, String>{
      ...defaultHeaders,
      'content-type': ?body?.contentType,
      for (final e in (headers ?? const {}).entries)
        e.key.toLowerCase(): e.value,
    };
    var uri = resolve(path, query);
    final auth = this.auth;
    if (auth != null) {
      final context = RestAuthContext(
        uri: uri,
        headers: merged,
        method: method.verb,
      );
      await auth.apply(context);
      if (context.queryParameters.isNotEmpty) {
        uri = uri.replace(
          queryParameters: {
            ...uri.queryParametersAll,
            ...context.queryParameters,
          },
        );
      }
    }
    return RestRequest(
      method: method,
      uri: uri,
      headers: Map.unmodifiable(merged),
      body: body,
    );
  }

  Future<RestResponse> _sendAndRead(
    RestRequest request,
    http.BaseRequest httpRequest,
    Duration? timeout,
    RestCancelToken? cancelToken,
  ) async {
    final started = Stopwatch()..start();
    _notifyRequest(request);
    try {
      final response = await _cancellable(
        request,
        cancelToken,
        () async {
          final streamed = await _http.send(httpRequest);
          final bytes = await _readLimited(request, streamed);
          return RestResponse(
            request: request,
            statusCode: streamed.statusCode,
            reasonPhrase: streamed.reasonPhrase,
            headers: streamed.headers,
            bodyBytes: bytes,
          );
        }().timeout(timeout ?? this.timeout),
      );
      _notifyResponse(response, started.elapsed);
      return response;
    } on Object catch (error, stackTrace) {
      final mapped = _mapError(request, error, timeout ?? this.timeout);
      _notifyError(request, mapped, stackTrace);
      if (identical(mapped, error)) rethrow;
      Error.throwWithStackTrace(mapped, stackTrace);
    }
  }

  /// Reads the body of [response], at most [maxResponseBytes].
  Future<Uint8List> _readLimited(
    RestRequest request,
    http.StreamedResponse response,
  ) async {
    final limit = maxResponseBytes;
    if (limit == null) return await response.stream.toBytes();
    final builder = BytesBuilder(copy: false);
    // Throwing inside the loop cancels the subscription and the transfer.
    await for (final chunk in response.stream) {
      if (builder.length + chunk.length > limit) {
        throw RestBadResponseException(
          request,
          statusCode: response.statusCode,
          bodyExcerpt: 'body larger than $limit bytes',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<http.StreamedResponse> _sendRaw(
    RestRequest request,
    http.BaseRequest httpRequest,
    Duration? timeout,
    RestCancelToken? cancelToken,
  ) async {
    _notifyRequest(request);
    try {
      return await _cancellable(
        request,
        cancelToken,
        _http.send(httpRequest).timeout(timeout ?? this.timeout),
      );
    } on Object catch (error, stackTrace) {
      final mapped = _mapError(request, error, timeout ?? this.timeout);
      _notifyError(request, mapped, stackTrace);
      if (identical(mapped, error)) rethrow;
      Error.throwWithStackTrace(mapped, stackTrace);
    }
  }

  /// Maps transport errors to [RestException]s; other errors (bugs) pass.
  static Object _mapError(RestRequest request, Object error, Duration? limit) =>
      switch (error) {
        RestException() => error,
        http.RequestAbortedException() => RestCancelledException(request),
        TimeoutException() => RestTimeoutException(request, timeout: limit),
        // ClientException, SocketException, HandshakeException, TlsException
        // and other I/O failures of the underlying client.
        Exception() => RestUnreachableException(request, cause: error),
        _ => error,
      };

  void _notifyRequest(RestRequest request) {
    for (final hook in hooks) {
      hook.onRequest(request);
    }
  }

  void _notifyResponse(RestResponse response, Duration elapsed) {
    auth?.onResponse(response);
    for (final hook in hooks) {
      hook.onResponse(response, elapsed);
    }
  }

  void _notifyError(RestRequest request, Object error, StackTrace stack) {
    for (final hook in hooks) {
      hook.onError(request, error, stack);
    }
  }
}

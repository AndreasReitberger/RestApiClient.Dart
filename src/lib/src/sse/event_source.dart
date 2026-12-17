import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ar_rest_api_client/src/rest_api_client.dart';
import 'package:ar_rest_api_client/src/rest_cancel_token.dart';
import 'package:ar_rest_api_client/src/rest_exception.dart';
import 'package:ar_rest_api_client/src/rest_request.dart';
import 'package:ar_rest_api_client/src/rest_response.dart';
import 'package:ar_rest_api_client/src/sse/server_sent_event.dart';

/// Server-sent events (`text/event-stream`) for a [RestApiClient].
extension RestServerSentEvents on RestApiClient {
  /// Opens [path] as an event stream and emits its events.
  ///
  /// The request goes through the client like any other: base URI, default
  /// headers, [RestApiClient.auth] (a `401` refreshes once), hooks, rate
  /// limit and the HTTP client, so certificate pinning applies too. The
  /// client's timeout covers the time until the headers arrive.
  ///
  /// Nothing is sent before the stream is listened to. Cancelling the
  /// subscription, or [cancelToken], closes the connection; a cancelled
  /// [cancelToken] also closes the stream.
  ///
  /// With [reconnect] (the default) a connection that ends, drops, times
  /// out, stays silent for [idleTimeout] or answers `5xx` or `429` is opened
  /// again after a delay, sending the last event id in `Last-Event-ID`. The
  /// delay starts at the `retry` time the server sent, else [retryDelay],
  /// doubles after each failed attempt up to [maxRetryDelay], and starts
  /// over once an event arrived. [onReconnect] learns why a connection is
  /// opened again. Other failures (`401`, `403`, `404`, a response that is
  /// not `text/event-stream`) end the stream with a [RestException]; `204
  /// No Content` ends it without error, as the server asks the client to
  /// stop. Without [reconnect] every failure ends the stream with an error
  /// and the end of the connection ends the stream.
  Stream<ServerSentEvent> events(
    String path, {
    Map<String, Object?>? query,
    Map<String, String>? headers,
    String? lastEventId,
    bool reconnect = true,
    Duration retryDelay = const Duration(seconds: 3),
    Duration maxRetryDelay = const Duration(minutes: 1),
    Duration? idleTimeout,
    RestCancelToken? cancelToken,
    void Function(Object reason)? onReconnect,
  }) {
    late final StreamController<ServerSentEvent> controller;
    var active = false;
    RestCancelToken? connection;
    Timer? waiting;
    Completer<void>? wait;
    var lastId = lastEventId;
    Duration? serverRetry;

    void stop() {
      active = false;
      connection?.cancel();
      waiting?.cancel();
      if (wait case final w? when !w.isCompleted) w.complete();
    }

    Future<void> pause(Duration delay) {
      final completer = wait = Completer<void>();
      waiting = Timer(delay, () {
        if (!completer.isCompleted) completer.complete();
      });
      return completer.future;
    }

    bool retryable(Object error) => switch (error) {
      RestServerException() ||
      RestRateLimitedException() ||
      RestUnreachableException() ||
      RestTimeoutException() => true,
      RestException() => false,
      // Errors while reading the body: a dropped connection.
      _ => true,
    };

    Future<void> run() async {
      var failures = 0;
      while (active) {
        final token = connection = RestCancelToken();
        var idle = false;
        Timer? idleTimer;
        void touch() {
          idleTimer?.cancel();
          if (idleTimeout case final timeout?) {
            idleTimer = Timer(timeout, () {
              idle = true;
              token.cancel();
            });
          }
        }

        Object? failure;
        StackTrace? failureStack;
        RestRequest? sent;
        try {
          final response = await openStream(
            path,
            query: query,
            headers: {
              'accept': 'text/event-stream',
              'cache-control': 'no-cache',
              'last-event-id': ?lastId,
              ...?headers,
            },
            cancelToken: token,
          );
          sent = response.request;
          if (response.statusCode == 204) {
            await response.stream.drain<void>();
            break;
          }
          if (!response.isSuccess) {
            throw RestException.fromResponse(
              await _readError(response.request, response),
            )!;
          }
          final type = response.headers['content-type'] ?? '';
          if (!type.toLowerCase().contains('text/event-stream')) {
            await response.stream.drain<void>().catchError((_) {});
            throw RestBadResponseException(
              response.request,
              statusCode: response.statusCode,
              bodyExcerpt: 'content-type $type is not text/event-stream',
            );
          }
          touch();
          await for (final event in parseServerSentEvents(
            response.stream,
            lastEventId: lastId,
            onActivity: touch,
            onRetry: (retry) => serverRetry = retry,
          )) {
            if (!active) break;
            lastId = event.id;
            failures = 0;
            controller.add(event);
          }
          if (idle) {
            failure = RestTimeoutException(
              response.request,
              timeout: idleTimeout,
            );
          }
        } on Object catch (error, stackTrace) {
          if (!active) break;
          failure = idle && sent != null
              ? RestTimeoutException(sent, timeout: idleTimeout)
              : error;
          failureStack = stackTrace;
        } finally {
          idleTimer?.cancel();
        }
        if (!active) break;
        if (!reconnect) {
          if (failure != null) controller.addError(failure, failureStack);
          break;
        }
        if (failure != null && !retryable(failure)) {
          controller.addError(failure, failureStack);
          break;
        }
        onReconnect?.call(failure ?? 'connection closed');
        final base = serverRetry ?? retryDelay;
        final delay = Duration(
          milliseconds: math.min(
            base.inMilliseconds * math.pow(2, failures).toInt(),
            math.max(maxRetryDelay.inMilliseconds, base.inMilliseconds),
          ),
        );
        if (failure != null) failures = math.min(failures + 1, 16);
        await pause(delay);
      }
      active = false;
      if (!controller.isClosed) await controller.close();
    }

    controller = StreamController<ServerSentEvent>(
      onListen: () {
        active = true;
        if (cancelToken != null) {
          if (cancelToken.isCancelled) {
            active = false;
          } else {
            cancelToken.whenCancelled.then((_) => stop()).ignore();
          }
        }
        unawaited(run());
      },
      onCancel: stop,
    );
    return controller.stream;
  }
}

/// Reads at most 4 KiB of an error body for the exception excerpt.
Future<RestResponse> _readError(
  RestRequest request,
  RestStreamResponse response,
) async {
  final builder = BytesBuilder(copy: false);
  try {
    await for (final chunk in response.stream) {
      builder.add(chunk);
      if (builder.length >= 4096) break;
    }
  } on Object {
    // The excerpt is best effort.
  }
  final bytes = builder.takeBytes();
  return RestResponse(
    request: request,
    statusCode: response.statusCode,
    headers: response.headers,
    bodyBytes: bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes,
  );
}

/// Encodes [events] as one `text/event-stream` body.
String encodeServerSentEvents(Iterable<ServerSentEvent> events) =>
    events.map((e) => e.encode()).join();

/// UTF-8 bytes of [events] in the `text/event-stream` format.
List<int> encodeServerSentEventBytes(Iterable<ServerSentEvent> events) =>
    utf8.encode(encodeServerSentEvents(events));

import 'dart:async';
import 'dart:convert';

import 'package:ar_rest_api_client/src/sse/server_sent_event.dart';
import 'package:http/http.dart' as http;

/// An HTTP client that answers every request with a server-sent event
/// stream the test controls, for code that uses `RestApiClient.events`.
///
/// Each request opens a [FakeEventStreamConnection] in [connections]; push
/// events with [FakeEventStreamConnection.send], drop the connection with
/// [FakeEventStreamConnection.close]. Set [nextStatus] to answer the next
/// request with another status code (for example `401` or `503`).
final class FakeEventStreamClient extends http.BaseClient {
  /// Connections opened so far, oldest first.
  final List<FakeEventStreamConnection> connections = [];

  /// Status codes for the next requests, used up one per request; empty
  /// means `200` with an event stream.
  final List<int> nextStatus = [];

  final _connected = StreamController<FakeEventStreamConnection>.broadcast();

  /// The most recent connection.
  FakeEventStreamConnection get last => connections.last;

  /// Emits each new connection.
  Stream<FakeEventStreamConnection> get onConnection => _connected.stream;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (nextStatus.isNotEmpty) {
      final status = nextStatus.removeAt(0);
      final body = utf8.encode('{"status": $status}');
      return http.StreamedResponse(
        Stream.value(body),
        status,
        request: request,
        contentLength: body.length,
        headers: const {'content-type': 'application/json'},
      );
    }
    final connection = FakeEventStreamConnection._(request);
    connections.add(connection);
    _connected.add(connection);
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) => connection.close()).ignore();
    }
    return http.StreamedResponse(
      connection._body.stream,
      200,
      request: request,
      headers: const {'content-type': 'text/event-stream; charset=utf-8'},
    );
  }
}

/// One open event stream of a [FakeEventStreamClient].
final class FakeEventStreamConnection {
  new _(this.request);

  /// The request that opened the stream (headers include `Last-Event-ID`).
  final http.BaseRequest request;

  final _body = StreamController<List<int>>();

  /// Whether the connection was closed by either side.
  bool get isClosed => _body.isClosed;

  /// Sends [event] to the client.
  void send(ServerSentEvent event) => sendRaw(event.encode());

  /// Sends [text] as it is, for example a comment (`: ping\n`).
  void sendRaw(String text) {
    if (!_body.isClosed) _body.add(utf8.encode(text));
  }

  /// Ends the response body, as a server that closes the connection.
  Future<void> close() async {
    if (!_body.isClosed) await _body.close();
  }

  /// Fails the response body, as a dropped connection.
  void fail([Object error = const _DroppedException()]) {
    if (_body.isClosed) return;
    _body
      ..addError(http.ClientException('$error', request.url))
      ..close().ignore();
  }
}

final class _DroppedException implements Exception {
  const new();

  @override
  String toString() => 'connection dropped';
}

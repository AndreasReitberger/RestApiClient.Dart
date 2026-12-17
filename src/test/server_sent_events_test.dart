import 'dart:async';
import 'dart:convert';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:ar_rest_api_client/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

Stream<List<int>> _chunks(List<String> parts) =>
    Stream.fromIterable(parts.map(utf8.encode));

Future<List<ServerSentEvent>> _parse(
  List<String> parts, {
  String? lastEventId,
}) => parseServerSentEvents(_chunks(parts), lastEventId: lastEventId).toList();

void main() {
  group('parseServerSentEvents', () {
    test('reads fields and dispatches on an empty line', () async {
      final events = await _parse([
        'event: device.job.settled\nid: 7\ndata: {"a":1}\n\n',
        'data: plain\n\n',
      ]);
      expect(events, hasLength(2));
      expect(events[0].event, 'device.job.settled');
      expect(events[0].id, '7');
      expect(events[0].json, {'a': 1});
      expect(events[1].event, ServerSentEvent.defaultType);
      // The last event id stays until the server sends another.
      expect(events[1].id, '7');
    });

    test('joins data lines and handles every line end', () async {
      final events = await _parse(['data: one\r\ndata:two\rdata:  three\n\n']);
      expect(events.single.data, 'one\ntwo\n three');
    });

    test('lines may be split across chunks', () async {
      final events = await _parse(['da', 'ta: hel', 'lo\n', '\n']);
      expect(events.single.data, 'hello');
    });

    test('skips comments, unknown fields and blocks without data', () async {
      final events = await _parse([
        ': keep-alive\n\n',
        'event: ping\n\n',
        'foo: bar\ndata\n\n',
      ]);
      expect(events.single.data, '');
      expect(events.single.event, ServerSentEvent.defaultType);
    });

    test('strips a byte order mark and drops an unterminated block', () async {
      final events = await _parse(['\uFEFFdata: a\n\ndata: b\n']);
      expect(events.single.data, 'a');
    });

    test('reads retry and ignores ids with NUL', () async {
      Duration? retry;
      final events = await parseServerSentEvents(
        _chunks(['retry: 1500\n\n', 'id: a\u0000b\ndata: x\nretry: no\n\n']),
        lastEventId: '3',
        onRetry: (r) => retry = r,
      ).toList();
      expect(retry, const Duration(milliseconds: 1500));
      expect(events.single.id, '3');
      expect(events.single.retry, isNull);
    });

    test('an empty id resets the last event id', () async {
      final events = await _parse(['id: 5\ndata: a\n\nid\ndata: b\n\n']);
      expect(events.map((e) => e.id), ['5', null]);
    });

    test('encode round-trips', () async {
      const event = ServerSentEvent(
        data: 'line 1\nline 2',
        event: 'update',
        id: '42',
        retry: Duration(seconds: 2),
      );
      final parsed = await _parse([event.encode()]);
      expect(parsed.single.data, event.data);
      expect(parsed.single.event, 'update');
      expect(parsed.single.id, '42');
      expect(parsed.single.retry, const Duration(seconds: 2));
      expect(
        encodeServerSentEvents([event, const ServerSentEvent()]),
        '${event.encode()}data:\n\n',
      );
    });
  });

  group('RestApiClient.events', () {
    late FakeEventStreamClient server;
    late RestApiClient client;

    setUp(() {
      server = FakeEventStreamClient();
      client = RestApiClient(
        baseUri: Uri.parse('http://printer.local:8080/api/v1'),
        httpClient: server,
        auth: BearerAuth('secret-token-9c'),
      );
      addTearDown(client.close);
    });

    Stream<ServerSentEvent> events({
      String? lastEventId,
      bool reconnect = true,
      Duration? idleTimeout,
      RestCancelToken? cancelToken,
      void Function(Object reason)? onReconnect,
    }) => client.events(
      'events',
      query: const {'types': 'device.state'},
      lastEventId: lastEventId,
      reconnect: reconnect,
      retryDelay: const Duration(milliseconds: 5),
      maxRetryDelay: const Duration(milliseconds: 20),
      idleTimeout: idleTimeout,
      cancelToken: cancelToken,
      onReconnect: onReconnect,
    );

    test('opens nothing before it is listened to', () async {
      events();
      await Future<void>.delayed(Duration.zero);
      expect(server.connections, isEmpty);
    });

    test('sends auth and accept headers and emits events', () async {
      final received = <ServerSentEvent>[];
      final subscription = events().listen(received.add);
      final connection = await server.onConnection.first;
      expect(connection.request.url.path, '/api/v1/events');
      expect(connection.request.url.queryParameters, {'types': 'device.state'});
      expect(
        connection.request.headers['authorization'],
        'Bearer secret-token-9c',
      );
      expect(connection.request.headers['accept'], 'text/event-stream');
      expect(connection.request.headers, isNot(contains('last-event-id')));

      connection
        ..send(const ServerSentEvent(data: '{"n":1}', id: '1'))
        ..sendRaw(': ping\n\n')
        ..send(const ServerSentEvent(data: '{"n":2}', id: '2'));
      await pumpEventQueue();
      expect(received.map((e) => e.json), [
        {'n': 1},
        {'n': 2},
      ]);
      await subscription.cancel();
      expect(connection.isClosed, isTrue);
    });

    test('reconnects with Last-Event-ID after the connection ends', () async {
      final reasons = <Object>[];
      final received = <String>[];
      final subscription = events(
        lastEventId: '0',
        onReconnect: reasons.add,
      ).listen((e) => received.add(e.data));
      final first = await server.onConnection.first;
      expect(first.request.headers['last-event-id'], '0');
      first.send(const ServerSentEvent(data: 'a', id: '10'));
      await pumpEventQueue();
      final second = server.onConnection.first;
      await first.close();
      final reconnected = await second;
      expect(reconnected.request.headers['last-event-id'], '10');
      reconnected.send(const ServerSentEvent(data: 'b', id: '11'));
      await pumpEventQueue();
      expect(received, ['a', 'b']);
      expect(reasons, ['connection closed']);
      await subscription.cancel();
    });

    test('reconnects after a dropped connection and a 503', () async {
      final reasons = <Object>[];
      final subscription = events(onReconnect: reasons.add).listen((_) {});
      final first = await server.onConnection.first;
      server.nextStatus.add(503);
      final next = server.onConnection.first;
      first.fail();
      final third = await next;
      expect(server.connections, hasLength(2));
      expect(reasons, [
        isA<http.ClientException>(),
        isA<RestServerException>(),
      ]);
      expect(third.isClosed, isFalse);
      await subscription.cancel();
    });

    test('a silent connection is opened again after idleTimeout', () async {
      final reasons = <Object>[];
      final subscription = events(
        idleTimeout: const Duration(milliseconds: 20),
        onReconnect: reasons.add,
      ).listen((_) {});
      await server.onConnection.first;
      await server.onConnection.first;
      expect(reasons.first, isA<RestTimeoutException>());
      await subscription.cancel();
    });

    test('401 ends the stream with an error', () async {
      server.nextStatus.add(401);
      await expectLater(
        events(),
        emitsInOrder([emitsError(isA<RestUnauthorizedException>()), emitsDone]),
      );
      expect(server.connections, isEmpty);
    });

    test('204 ends the stream without error', () async {
      final client = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient((_) async => http.Response('', 204)),
      );
      addTearDown(client.close);
      await expectLater(client.events('events'), emitsDone);
    });

    test('a response that is not an event stream is a bad response', () async {
      final client = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: MockClient(
          (_) async => http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(client.close);
      await expectLater(
        client.events('events'),
        emitsInOrder([emitsError(isA<RestBadResponseException>()), emitsDone]),
      );
    });

    test('without reconnect the end of the connection ends the stream', () {
      final done = expectLater(
        events(reconnect: false).map((e) => e.data),
        emitsInOrder(['only', emitsDone]),
      );
      server.onConnection.first.then((connection) async {
        connection.send(const ServerSentEvent(data: 'only'));
        await connection.close();
      }).ignore();
      return done;
    });

    test('a cancel token closes connection and stream', () async {
      final token = RestCancelToken();
      final done = expectLater(events(cancelToken: token), emitsDone);
      final connection = await server.onConnection.first;
      token.cancel();
      await done;
      expect(connection.isClosed, isTrue);
      expect(server.connections, hasLength(1));
    });

    test('a refreshed token is used after a 401', () async {
      var refreshed = false;
      final client = RestApiClient(
        baseUri: Uri.parse('http://printer.local'),
        httpClient: server,
        auth: TokenRefreshAuth(
          tokens: const AuthTokens(accessToken: 'old'),
          onRefresh: (_) async {
            refreshed = true;
            return const AuthTokens(accessToken: 'new');
          },
        ),
      );
      addTearDown(client.close);
      server.nextStatus.add(401);
      final subscription = client.events('events').listen((_) {});
      final connection = await server.onConnection.first;
      expect(refreshed, isTrue);
      expect(connection.request.headers['authorization'], 'Bearer new');
      await subscription.cancel();
    });
  });
}

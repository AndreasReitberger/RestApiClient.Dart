import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:ar_rest_api_client/testing.dart';
import 'package:test/test.dart';

void main() {
  late FakeWebSocketServer server;

  setUp(() => server = FakeWebSocketServer());

  RestWebSocket socket({
    RestAuth? auth,
    ReconnectPolicy? reconnect,
    Duration? pingInterval,
    Object? Function()? pingMessage,
    Iterable<Object?> Function()? commandsOnConnect,
    RestWebSocketConnector? connector,
    Duration connectTimeout = const Duration(seconds: 1),
  }) {
    final socket = RestWebSocket(
      uri: Uri.parse('ws://printer.local:7125/websocket?client=app'),
      auth: auth,
      headers: const {'X-Client': 'test'},
      reconnect:
          reconnect ??
          ReconnectPolicy(baseDelay: const Duration(milliseconds: 5)),
      pingInterval: pingInterval,
      pingMessage: pingMessage,
      commandsOnConnect: commandsOnConnect,
      connectTimeout: connectTimeout,
      connector: connector ?? server.connect,
    );
    addTearDown(socket.close);
    return socket;
  }

  group('connect', () {
    test('sends headers and header authentication', () async {
      final ws = socket(auth: const ApiKeyAuth.header('secret-key'));
      await ws.connect();

      expect(ws.state, RestWebSocketState.connected);
      expect(server.last.headers, {
        'x-client': 'test',
        'x-api-key': 'secret-key',
      });
      expect(server.last.uri.queryParameters, {'client': 'app'});
    });

    test('adds query authentication to the URI', () async {
      final ws = socket(auth: const ApiKeyAuth.query('secret-key'));
      await ws.connect();
      expect(server.last.uri.queryParameters, {
        'client': 'app',
        'apikey': 'secret-key',
      });
    });

    test('a refused first connection throws without secrets', () async {
      server.refuseNext = 1;
      final ws = socket(auth: const ApiKeyAuth.query('secret-key'));
      final error = await ws.connect().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      expect(error, isA<RestUnreachableException>());
      expect(error.toString(), isNot(contains('secret-key')));
      expect(ws.state, RestWebSocketState.closed);
    });

    test('a hanging handshake times out', () async {
      final pending = Completer<RestWebSocketConnection>();
      final ws = socket(
        connector: (uri, {required headers, protocols}) => pending.future,
        connectTimeout: const Duration(milliseconds: 20),
      );
      await expectLater(ws.connect(), throwsA(isA<RestTimeoutException>()));
    });

    test('can only be called once', () async {
      final ws = socket();
      await ws.connect();
      expect(ws.connect, throwsStateError);
    });
  });

  group('messages', () {
    test('streams raw and JSON messages', () async {
      final ws = socket();
      final raw = <Object?>[];
      final json = <Object?>[];
      final errors = <Object>[];
      ws.messages.listen(raw.add);
      ws.json.listen(json.add, onError: errors.add);
      await ws.connect();

      server.last
        ..push({'method': 'notify_status_update'})
        ..push(utf8.encode('[1, 2]'))
        ..push('not json');
      await pumpEventQueue();

      expect(raw, hasLength(3));
      expect(json, [
        {'method': 'notify_status_update'},
        [1, 2],
      ]);
      expect(errors.single, isA<RestDecodeException>());
    });

    test('sends strings as is and other values as JSON', () async {
      final ws = socket();
      await ws.connect();
      ws
        ..send('ping')
        ..send({'jsonrpc': '2.0', 'id': 1});
      expect(server.last.sent, ['ping', '{"jsonrpc":"2.0","id":1}']);
    });

    test('send throws while not connected', () {
      expect(() => socket().send('x'), throwsStateError);
    });
  });

  group('keep-alive and commands', () {
    test('sends commands after every connect', () async {
      var round = 0;
      final ws = socket(
        commandsOnConnect: () => [
          {'subscribe': 'status', 'round': ++round},
        ],
      );
      await ws.connect();
      expect(server.last.sentJson, [
        {'subscribe': 'status', 'round': 1},
      ]);

      final reconnected = server.onConnection.first;
      await server.last.drop();
      await reconnected;
      await pumpEventQueue();
      expect(server.connections, hasLength(2));
      expect(server.last.sentJson, [
        {'subscribe': 'status', 'round': 2},
      ]);
    });

    test('pings at the interval', () async {
      final ws = socket(
        pingInterval: const Duration(milliseconds: 10),
        pingMessage: () => {'action': 'ping'},
      );
      await ws.connect();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(server.last.sentJson.length, greaterThanOrEqualTo(2));
      expect(server.last.sentJson.first, {'action': 'ping'});

      await ws.close();
      final count = server.last.sent.length;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(server.last.sent, hasLength(count), reason: 'pings stopped');
    });
  });

  group('reconnect', () {
    test('reconnects after drops and errors with fresh auth', () async {
      var token = 'token-1';
      final ws = socket(auth: BearerAuth.dynamic(() => token));
      final states = <RestWebSocketState>[];
      ws.states.listen(states.add);
      await ws.connect();

      token = 'token-2';
      var next = server.onConnection.first;
      await server.last.drop();
      await next;
      expect(server.last.headers['authorization'], 'Bearer token-2');

      next = server.onConnection.first;
      await server.last.fail();
      await next;
      await pumpEventQueue();

      expect(ws.state, RestWebSocketState.connected);
      expect(server.connections, hasLength(3));
      expect(states, [
        RestWebSocketState.connecting,
        RestWebSocketState.connected,
        RestWebSocketState.reconnecting,
        RestWebSocketState.connected,
        RestWebSocketState.reconnecting,
        RestWebSocketState.connected,
      ]);
    });

    test('keeps trying while the server refuses', () async {
      final ws = socket();
      await ws.connect();
      server.refuseNext = 3;
      final next = server.onConnection.first;
      await server.last.drop();
      await next;
      await pumpEventQueue();
      expect(ws.state, RestWebSocketState.connected);
      expect(server.connections, hasLength(2));
    });

    test('gives up after maxAttempts and closes the streams', () async {
      final ws = socket(
        reconnect: ReconnectPolicy(
          maxAttempts: 2,
          baseDelay: const Duration(milliseconds: 1),
        ),
      );
      final done = Completer<void>();
      ws.messages.listen(null, onDone: done.complete);
      await ws.connect();
      server.refuseNext = 5;
      await server.last.drop();
      await done.future;
      expect(ws.state, RestWebSocketState.closed);
      expect(ws.lastError, isA<RestUnreachableException>());
      expect(server.refuseNext, 3);
    });

    test('ReconnectPolicy.none closes on the first drop', () async {
      final ws = socket(reconnect: ReconnectPolicy.none);
      await ws.connect();
      final closed = ws.states.firstWhere(
        (s) => s == RestWebSocketState.closed,
      );
      await server.last.drop();
      await closed;
      expect(server.connections, hasLength(1));
    });

    test('backoff grows and is capped', () {
      final policy = ReconnectPolicy(
        maxDelay: const Duration(seconds: 5),
        jitter: 0,
      );
      expect(policy.delayFor(1), const Duration(seconds: 1));
      expect(policy.delayFor(3), const Duration(seconds: 4));
      expect(policy.delayFor(10), const Duration(seconds: 5));
      expect(policy.allows(1000), isTrue);
    });
  });

  group('close', () {
    test('closes the connection and stops reconnecting', () async {
      final ws = socket();
      final done = Completer<void>();
      ws.messages.listen(null, onDone: done.complete);
      await ws.connect();
      final connection = server.last;

      await ws.close(1000, 'bye');
      await done.future;
      expect(connection.isClosed, isTrue);
      expect(connection.closeCode, 1000);
      expect(ws.state, RestWebSocketState.closed);
      await pumpEventQueue();
      expect(server.connections, hasLength(1));
      await ws.close();
    });

    test('stops a pending reconnect', () async {
      final ws = socket(
        reconnect: ReconnectPolicy(baseDelay: const Duration(seconds: 10)),
      );
      await ws.connect();
      final reconnecting = ws.states.firstWhere(
        (s) => s == RestWebSocketState.reconnecting,
      );
      await server.last.drop();
      await reconnecting;
      await ws.close();
      expect(ws.state, RestWebSocketState.closed);
      expect(server.connections, hasLength(1));
    });
  });

  test('connects to a real WebSocket server', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) async {
      final key = request.headers.value('x-api-key');
      final ws = await WebSocketTransformer.upgrade(request);
      ws.add(jsonEncode({'hello': key}));
      ws.listen(ws.add);
    });

    final ws = RestWebSocket(
      uri: Uri.parse('ws://127.0.0.1:${http.port}/'),
      auth: const ApiKeyAuth.header('local-key'),
    );
    addTearDown(ws.close);
    final messages = ws.json.take(2).toList();
    await ws.connect();
    ws.send({'echo': true});
    expect(await messages, [
      {'hello': 'local-key'},
      {'echo': true},
    ]);
  });
}

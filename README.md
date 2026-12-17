# RestApiClient.Dart

The Dart version of our [`RestApiClient`](https://github.com/AndreasReitberger/RestApiClientSharp):
the shared REST and WebSocket foundation for our Dart API libraries.

| Package | Path | Description |
| --- | --- | --- |
| `ar_rest_api_client` | [`src/`](src/) | HTTP requests, authentication, error model, retry and rate limiting, reconnecting WebSocket, certificate pinning, test helpers |

Used by:

- [Print3dServer.Dart](https://github.com/AndreasReitberger/Print3dServer.Dart) - OctoPrint, Moonraker and Repetier-Server clients
- [LexwareOfficeClient.Dart](https://github.com/AndreasReitberger/LexwareOfficeClient.Dart) - Lexware Office (lexoffice) client

## Status

Work in progress, see the [0.1.0 milestone](https://github.com/AndreasReitberger/RestApiClient.Dart/milestone/1).

## Usage

Until the package is published on pub.dev, add it as a git dependency:

```yaml
dependencies:
  ar_rest_api_client:
    git:
      url: https://github.com/AndreasReitberger/RestApiClient.Dart.git
      path: src
      ref: main
```

### Example

```dart
final api = RestApiClient(
  baseUri: Uri.parse('http://printer.local:7125'),
  auth: ApiKeyAuth.header(apiKey), // or BearerAuth, DigestAuth, TokenRefreshAuth, ...
  retry: RetryPolicy(), // optional: backoff for 429/502/503/504 and timeouts
  rateLimiter: TokenBucketRateLimiter.perSecond(2), // optional
);
final response = await api.get('/server/files/list', query: {'root': 'gcodes'});
if (response.isSuccess) {
  final files = response.decodeObject((json) => json['result'] as List);
}
api.close();
```

## Design

- Pure Dart on top of `package:http` and `package:web_socket_channel`, no Flutter dependency.
- Used by composition: API clients hold a client instance instead of extending a base class.
- One sealed error model (unreachable, timeout, unauthorized, rate limited, ...) that apps map to their own messages.
- Secrets are never logged.

### WebSocket

```dart
final socket = RestWebSocket(
  uri: Uri.parse('ws://printer.local:7125/websocket'),
  auth: ApiKeyAuth.header(apiKey),
  pingInterval: const Duration(seconds: 30),
  pingMessage: () => {'action': 'ping'},
  commandsOnConnect: () => [
    {'jsonrpc': '2.0', 'method': 'printer.objects.subscribe', 'id': 1},
  ],
);
socket.json.listen(handleMessage);
socket.states.listen((state) => print(state.name));
await socket.connect();
// ...
await socket.close();
```

After a lost connection the socket reconnects with exponential backoff (`ReconnectPolicy`, unlimited by default), authenticates again and resends `commandsOnConnect`. Browsers cannot send handshake headers, so use query authentication on the web. In tests, pass `FakeWebSocketServer().connect` from `package:ar_rest_api_client/testing.dart` as `connector`.

### Server-sent events

```dart
final subscription = api
    .events('api/v1/events', idleTimeout: const Duration(minutes: 1))
    .listen((event) => handle(event.event, event.json));
// ...
await subscription.cancel();
```

`events` sends the request through the client (auth, headers, pinning) and parses the `text/event-stream` body. A connection that ends, drops, stays silent for `idleTimeout` or answers `5xx`/`429` is opened again with `Last-Event-ID` and a growing delay (the server's `retry` or `retryDelay`, up to `maxRetryDelay`); `401`, `403`, `404` and a body that is not an event stream end the stream with the `RestException`, `204` ends it quietly. In tests, pass a `FakeEventStreamClient` from `package:ar_rest_api_client/testing.dart` as `httpClient` and push events into its connections.

### Self-signed certificates and the local network

```dart
// Plain HTTP only inside the LAN.
if (!LocalNetwork.allowsUri(uri)) throw ArgumentError('Use HTTPS');

// Show the fingerprint, let the user confirm it, then pin it.
final certificate = await fetchCertificate(uri);
final api = RestApiClient(
  baseUri: uri,
  httpClient: createPinnedClient(certificate.sha256),
);
```

A pinned client accepts the pinned certificate and CA-signed ones, nothing else: there is no "trust all". `RestWebSocket(certificateSha256: ...)` pins `wss://` the same way. Browsers handle certificates themselves, so pinning is not available on the web (`certificatePinningSupported` is `false`).

### Testing with fixtures

`package:ar_rest_api_client/testing.dart` answers requests from JSON fixture files and records anonymised fixtures from a real server:

```dart
final api = RestApiClient(
  baseUri: Uri.parse('http://printer.local'),
  httpClient: FixtureClient.fromDirectory('test/fixtures/octoprint/1.10'),
);
```

Fixture format: `{"request": {"method", "path", "query"}, "response": {"status", "headers", "body"}}`. `RecordingClient` drops API keys, tokens and cookies and replaces the host name; review recorded files before committing them.

## Development

```sh
cd src
dart pub get
dart format .
dart analyze --fatal-infos
dart test
```

## License

Apache License 2.0, see [LICENSE](LICENSE).

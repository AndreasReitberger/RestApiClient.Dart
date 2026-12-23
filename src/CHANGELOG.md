## 0.0.11

- `RestApiClient.maxResponseBytes` (default 64 MiB, `null` for no limit):
  `send` and `upload` stop reading a larger response body and throw a
  `RestBadResponseException`, so a broken or malicious server cannot fill
  the memory. `download` and `openStream` are not limited.

## 0.0.10

- Server-sent events: `RestApiClient.events(path)` returns a
  `Stream<ServerSentEvent>` (`data`, `event`, `id`, `retry`, `json`) from a
  `text/event-stream` response, sent like any request (auth with one
  refresh after `401`, headers, hooks, rate limit, pinning). It reconnects
  with `Last-Event-ID` and a growing delay after the connection ends, drops,
  stays silent for `idleTimeout` or answers `5xx`/`429`; `401`, `403`,
  `404` and other content types end the stream with the `RestException`,
  `204` ends it without error. Cancelling the subscription or a
  `RestCancelToken` closes the connection. Works on the web.
- `parseServerSentEvents` (WHATWG parsing rules), `ServerSentEvent.encode`
  and `encodeServerSentEvents`.
- Testing: `FakeEventStreamClient` answers requests with event streams the
  test controls (send, close, fail, status codes).

## 0.0.9

- `DigestAuth` (HTTP Digest, RFC 7616/2617/2069): answers the
  `WWW-Authenticate` challenge of a `401` once, then signs every request
  with an increasing nonce count; `MD5`, `SHA-256` and `-sess` variants,
  `qop=auth` or none. Stale and new nonces are followed, a repeated `401`
  with the same nonce is returned to the caller. Native platforms only
  (browsers handle Digest themselves). Needed for PrusaLink.
- `RestAuthContext.method` (HTTP method, `GET` by default).
- `openStream` and `download` pass `401` responses to `RestAuth.onResponse`
  before asking the auth to refresh.

## 0.0.8

- Certificate pinning: `createPinnedClient(sha256)` trusts exactly one
  pinned (for example self-signed) certificate in addition to CA-signed
  ones; `RestWebSocket.certificateSha256` does the same for `wss://`.
  `fetchCertificate(uri)` returns `CertificateInfo` (fingerprint, subject,
  issuer, validity) so apps can ask the user to trust it.
  `normalizeSha256Fingerprint`. Not available on the web
  (`certificatePinningSupported`).
- `LocalNetwork.isLocalHost`, `isLocalUri` and `allowsUri` (plain HTTP only
  for loopback, private, link-local and `.local` hosts).
- Depends on `crypto`.

## 0.0.7

- `RestWebSocket`: header or query authentication (applied on every
  connect), raw and JSON message streams, `send` (JSON for non-strings),
  optional keep-alive (`pingInterval`, `pingMessage`), `commandsOnConnect`,
  automatic reconnect with backoff (`ReconnectPolicy`), state stream and
  clean `close`. Handshake headers on VM/Flutter native; browsers need query
  authentication.
- `FakeWebSocketServer` in `package:ar_rest_api_client/testing.dart`.

## 0.0.6

- `package:ar_rest_api_client/testing.dart` (VM tests): `Fixture`,
  `FixtureClient` (answers from JSON fixture files) and `RecordingClient`
  (records anonymised fixtures from a real server).

## 0.0.5

- `RetryPolicy` (exponential backoff with jitter, `Retry-After`, 429/502/503/504,
  timeouts and unreachable servers; idempotent methods by default).
- `TokenBucketRateLimiter` (`perSecond`) via `RestApiClient.rateLimiter`.
- `RestCancelToken` for all requests, `RestCancelledException`.

## 0.0.4

- Sealed `RestException` with `RestUnreachableException`,
  `RestTimeoutException`, `RestUnauthorizedException`,
  `RestForbiddenException`, `RestNotFoundException`, `RestConflictException`,
  `RestRateLimitedException` (`Retry-After`), `RestServerException`,
  `RestBadResponseException` and `RestDecodeException`.
- Transport errors and timeouts are thrown as `RestUnreachableException` and
  `RestTimeoutException` (breaking: before `ClientException`/`TimeoutException`).
- `RestResponse.ensureSuccess()`, decode helpers throw `RestDecodeException`.
- `RestApiClient.checkOnline()`.

## 0.0.3

- Authentication: `RestApiClient.auth` with `ApiKeyAuth` (header or query),
  `BearerAuth`, `BasicAuth`, `TokenRefreshAuth` (refresh once on 401 and
  repeat the request), `SessionCookieAuth` and `CombinedAuth`.
- `RestFile.openRead()` replaces `RestFile.stream`; in-memory files can be
  sent again after a token refresh.

## 0.0.2

- `RestApiClient`: requests relative to a base URI with default headers, query
  parameters, JSON/text/bytes/form bodies, multipart upload, download with
  progress, streamed responses, timeouts and hooks.
- `RestResponse` with JSON decoding helpers.

## 0.0.1

- Package structure, CI and repository conventions.

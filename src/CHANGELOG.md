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

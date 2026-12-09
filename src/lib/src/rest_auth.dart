import 'dart:async';
import 'dart:convert';

import 'package:ar_rest_api_client/src/rest_response.dart';

/// Headers and query parameters of a request that a [RestAuth] may change.
final class RestAuthContext {
  /// Creates a context; [headers] use lower case names.
  new({required this.uri, required this.headers, this.method = 'GET'})
    : queryParameters = {};

  /// The request URI before authentication was applied.
  final Uri uri;

  /// The HTTP method (upper case), for auths that sign it such as Digest.
  final String method;

  /// Request headers (lower case names), modifiable.
  final Map<String, String> headers;

  /// Additional query parameters, modifiable.
  final Map<String, String> queryParameters;
}

/// Authentication applied to every request of a `RestApiClient`.
///
/// Implementations must not expose secrets in `toString()`.
abstract class RestAuth {
  /// Const constructor for subclasses.
  const new();

  /// Adds credentials to a request.
  FutureOr<void> apply(RestAuthContext context);

  /// Called after a `401 Unauthorized` response. Returns `true` if new
  /// credentials are available and the request should be sent once more.
  Future<bool> refresh() async => false;

  /// Called with every response, for example to capture session cookies.
  void onResponse(RestResponse response) {}

  @override
  String toString() => '$runtimeType(redacted)';
}

/// A static API key sent as header or query parameter.
final class ApiKeyAuth extends RestAuth {
  /// Sends [apiKey] in the header [name] (default `x-api-key`).
  const new header(this.apiKey, {this.name = 'x-api-key'}) : inQuery = false;

  /// Sends [apiKey] as query parameter [name] (default `apikey`).
  const new query(this.apiKey, {this.name = 'apikey'}) : inQuery = true;

  /// The key.
  final String apiKey;

  /// Header or query parameter name.
  final String name;

  /// Whether the key goes into the query instead of a header.
  final bool inQuery;

  @override
  void apply(RestAuthContext context) {
    if (inQuery) {
      context.queryParameters[name] = apiKey;
    } else {
      context.headers[name.toLowerCase()] = apiKey;
    }
  }
}

/// `Authorization: Bearer <token>`.
final class BearerAuth extends RestAuth {
  /// Sends a fixed [token].
  new(String token) : _token = (() => token);

  /// Reads the token for every request, for example from secure storage.
  /// No header is sent while it returns `null`.
  new dynamic(FutureOr<String?> Function() token) : _token = token;

  final FutureOr<String?> Function() _token;

  @override
  Future<void> apply(RestAuthContext context) async {
    final token = await _token();
    if (token != null) context.headers['authorization'] = 'Bearer $token';
  }
}

/// HTTP Basic authentication.
final class BasicAuth extends RestAuth {
  /// Creates Basic credentials.
  const new(this.username, this.password);

  /// User name.
  final String username;

  /// Password.
  final String password;

  @override
  void apply(RestAuthContext context) {
    final encoded = base64.encode(utf8.encode('$username:$password'));
    context.headers['authorization'] = 'Basic $encoded';
  }
}

/// Access and refresh token returned by a login or refresh call.
final class AuthTokens {
  /// Creates a token pair.
  const new({required this.accessToken, this.refreshToken});

  /// Token sent with requests.
  final String accessToken;

  /// Token used to get a new [accessToken], if the server issues one.
  final String? refreshToken;

  @override
  String toString() => 'AuthTokens(redacted)';
}

/// Bearer token that is refreshed once when the server answers `401`.
///
/// `onRefresh` gets the current tokens and returns new ones, or `null` if
/// the user has to log in again. It should use a separate client (or the
/// same client without this auth) so the refresh call is not authenticated
/// with the expired token. [onTokensChanged] lets the app persist new tokens
/// in secure storage. Concurrent `401` responses trigger one refresh.
final class TokenRefreshAuth extends RestAuth {
  /// Creates the auth with the tokens of a previous login, if any.
  new({
    required this._onRefresh,
    this._tokens,
    this.onTokensChanged,
    this.scheme = 'Bearer',
    this.headerName = 'authorization',
  });

  final Future<AuthTokens?> Function(AuthTokens? current) _onRefresh;

  /// Called after the tokens changed (`null` after a failed refresh).
  final void Function(AuthTokens? tokens)? onTokensChanged;

  /// Prefix of the header value, `Bearer` by default; empty for the raw token.
  final String scheme;

  /// Header that carries the token.
  final String headerName;

  AuthTokens? _tokens;
  Future<bool>? _refreshing;

  /// The current tokens.
  AuthTokens? get tokens => _tokens;

  /// Replaces the tokens, for example after a login.
  set tokens(AuthTokens? value) {
    _tokens = value;
    onTokensChanged?.call(value);
  }

  @override
  void apply(RestAuthContext context) {
    final token = _tokens?.accessToken;
    if (token == null) return;
    context.headers[headerName.toLowerCase()] = scheme.isEmpty
        ? token
        : '$scheme $token';
  }

  @override
  Future<bool> refresh() => _refreshing ??= () async {
    try {
      final next = await _onRefresh(_tokens);
      tokens = next;
      return next != null;
    } finally {
      _refreshing = null;
    }
  }();
}

/// Keeps cookies set by the server (session login) and sends them back.
///
/// Cookies are kept in memory per client; attributes like `Path` and
/// `Expires` are ignored.
final class SessionCookieAuth extends RestAuth {
  /// Creates an empty cookie store, optionally with known [cookies].
  new({Map<String, String> cookies = const {}}) : _cookies = {...cookies};

  final Map<String, String> _cookies;

  /// Current cookies by name.
  Map<String, String> get cookies => Map.unmodifiable(_cookies);

  /// Removes all cookies, for example on logout.
  void clear() => _cookies.clear();

  @override
  void apply(RestAuthContext context) {
    if (_cookies.isEmpty) return;
    final existing = context.headers['cookie'];
    final ours = _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
    context.headers['cookie'] = existing == null ? ours : '$existing; $ours';
  }

  @override
  void onResponse(RestResponse response) {
    final header = response.headers['set-cookie'];
    if (header == null) return;
    // package:http joins several Set-Cookie headers with commas; split only
    // where a new `name=` follows, not inside `Expires=Wed, 01 Jan ...`.
    for (final cookie in header.split(RegExp(r',(?=\s*[^;,=\s]+=)'))) {
      final pair = cookie.split(';').first.trim();
      final index = pair.indexOf('=');
      if (index <= 0) continue;
      final name = pair.substring(0, index);
      final value = pair.substring(index + 1);
      if (value.isEmpty ||
          RegExp('max-age=0', caseSensitive: false).hasMatch(cookie)) {
        _cookies.remove(name);
      } else {
        _cookies[name] = value;
      }
    }
  }
}

/// Applies several auths in order, for example an API key plus cookies.
final class CombinedAuth extends RestAuth {
  /// Combines [auths].
  const new(this.auths);

  /// The combined auths.
  final List<RestAuth> auths;

  @override
  Future<void> apply(RestAuthContext context) async {
    for (final auth in auths) {
      await auth.apply(context);
    }
  }

  @override
  Future<bool> refresh() async {
    var refreshed = false;
    for (final auth in auths) {
      if (await auth.refresh()) refreshed = true;
    }
    return refreshed;
  }

  @override
  void onResponse(RestResponse response) {
    for (final auth in auths) {
      auth.onResponse(response);
    }
  }
}

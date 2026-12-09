import 'dart:convert';
import 'dart:math';

import 'package:ar_rest_api_client/src/rest_auth.dart';
import 'package:ar_rest_api_client/src/rest_response.dart';
import 'package:crypto/crypto.dart';

/// HTTP Digest authentication (RFC 7616, compatible with RFC 2617/2069).
///
/// The first request goes out without credentials. The server answers
/// `401` with a `WWW-Authenticate: Digest ...` challenge, which this auth
/// reads; the client then repeats the request once with the answer. Later
/// requests answer the known challenge right away (increasing nonce count),
/// so only a new or stale nonce costs another round trip.
///
/// Supports `qop=auth` (and servers without `qop`) and the algorithms
/// `MD5`, `SHA-256` and their `-sess` variants. A repeated `401` with the
/// same nonce means wrong credentials and is returned to the caller.
///
/// Used for example by PrusaLink (user `maker` and the printer password).
/// On the web the browser handles Digest itself and usually hides the
/// challenge, so this auth only works on native platforms there.
final class DigestAuth extends RestAuth {
  /// Creates Digest credentials.
  new(this.username, this.password, {Random? random})
    : _random = random ?? Random.secure();

  /// User name.
  final String username;

  /// Password.
  final String password;

  final Random _random;
  DigestChallenge? _challenge;
  DigestChallenge? _pending;
  int _nonceCount = 0;

  /// The challenge currently answered, `null` before the first `401`.
  DigestChallenge? get challenge => _challenge;

  @override
  void apply(RestAuthContext context) {
    final challenge = _challenge;
    if (challenge == null) return;
    _nonceCount++;
    context.headers['authorization'] = authorizationFor(
      challenge,
      method: context.method,
      uri: context.uri,
      nonceCount: _nonceCount,
      cnonce: _newCnonce(),
    );
  }

  @override
  void onResponse(RestResponse response) {
    if (response.statusCode != 401) return;
    final header = response.headers['www-authenticate'];
    if (header == null) return;
    _pending = DigestChallenge.tryParse(header) ?? _pending;
  }

  @override
  Future<bool> refresh() async {
    final pending = _pending;
    _pending = null;
    if (pending == null) return false;
    final current = _challenge;
    // Same nonce again and not stale: the credentials are wrong.
    if (current != null && current.nonce == pending.nonce && !pending.stale) {
      return false;
    }
    _challenge = pending;
    _nonceCount = 0;
    return true;
  }

  /// Computes the `Authorization` header value for [challenge].
  ///
  /// Public for tests with fixed [cnonce] values.
  String authorizationFor(
    DigestChallenge challenge, {
    required String method,
    required Uri uri,
    required int nonceCount,
    required String cnonce,
  }) {
    final hash = challenge.hash;
    final digestUri = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    final path = digestUri.isEmpty ? '/' : digestUri;
    final nc = nonceCount.toRadixString(16).padLeft(8, '0');
    var ha1 = hash('$username:${challenge.realm}:$password');
    if (challenge.isSession) {
      ha1 = hash('$ha1:${challenge.nonce}:$cnonce');
    }
    final ha2 = hash('${method.toUpperCase()}:$path');
    final qop = challenge.qopAuth ? 'auth' : null;
    final response = qop == null
        ? hash('$ha1:${challenge.nonce}:$ha2')
        : hash('$ha1:${challenge.nonce}:$nc:$cnonce:$qop:$ha2');
    final parts = <String>[
      'username="${_quote(username)}"',
      'realm="${_quote(challenge.realm)}"',
      'nonce="${_quote(challenge.nonce)}"',
      'uri="${_quote(path)}"',
      if (challenge.algorithm != null) 'algorithm=${challenge.algorithm}',
      'response="$response"',
      if (challenge.opaque != null) 'opaque="${_quote(challenge.opaque!)}"',
      if (qop != null) ...['qop=$qop', 'nc=$nc', 'cnonce="$cnonce"'],
    ];
    return 'Digest ${parts.join(', ')}';
  }

  String _newCnonce() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _quote(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}

/// A parsed `WWW-Authenticate: Digest ...` challenge.
final class DigestChallenge {
  /// Creates a challenge.
  const new({
    required this.realm,
    required this.nonce,
    this.opaque,
    this.algorithm,
    this.qop = const [],
    this.stale = false,
  });

  /// Protection space.
  final String realm;

  /// Server nonce.
  final String nonce;

  /// Opaque value to send back unchanged.
  final String? opaque;

  /// Algorithm as sent by the server (`MD5` if `null`).
  final String? algorithm;

  /// Offered quality of protection values (for example `auth`).
  final List<String> qop;

  /// Whether the previous nonce expired (credentials were right).
  final bool stale;

  /// Whether `qop=auth` is offered.
  bool get qopAuth => qop.contains('auth');

  /// Whether the algorithm is a `-sess` variant.
  bool get isSession => (algorithm ?? '').toLowerCase().endsWith('-sess');

  /// Hex hash function of the algorithm.
  String Function(String) get hash {
    final digest = _digestFor(algorithm);
    if (digest == null) {
      throw UnsupportedError('Digest algorithm $algorithm');
    }
    return (value) => digest.convert(utf8.encode(value)).toString();
  }

  static Hash? _digestFor(String? algorithm) =>
      switch ((algorithm ?? 'MD5').toUpperCase().replaceAll('-SESS', '')) {
        'MD5' => md5,
        'SHA-256' => sha256,
        _ => null,
      };

  static final _parameter = RegExp(
    r'([A-Za-z0-9_-]+)\s*=\s*("((?:[^"\\]|\\.)*)"|[^\s,]+)',
  );

  /// Parses the Digest challenge in a `WWW-Authenticate` header value.
  ///
  /// Returns `null` if the header has no Digest challenge or the algorithm
  /// is not supported. Other schemes in the same header (for example
  /// `Basic`) are ignored.
  static DigestChallenge? tryParse(String header) {
    final start = RegExp(r'digest\s+', caseSensitive: false).firstMatch(header);
    if (start == null) return null;
    final rest = header.substring(start.end);
    final values = <String, String>{};
    var position = 0;
    for (final match in _parameter.allMatches(rest)) {
      // Stop at the next scheme (a token followed by a space, not `=`).
      final gap = rest.substring(position, match.start);
      if (RegExp(r'[A-Za-z]+\s+[A-Za-z]').hasMatch(gap)) break;
      position = match.end;
      final quoted = match.group(3);
      values[match.group(1)!.toLowerCase()] = quoted != null
          ? quoted.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!)
          : match.group(2)!;
    }
    final realm = values['realm'];
    final nonce = values['nonce'];
    if (realm == null || nonce == null) return null;
    if (_digestFor(values['algorithm']) == null) return null;
    return DigestChallenge(
      realm: realm,
      nonce: nonce,
      opaque: values['opaque'],
      algorithm: values['algorithm'],
      qop: [
        for (final q in (values['qop'] ?? '').split(','))
          if (q.trim().isNotEmpty) q.trim().toLowerCase(),
      ],
      stale: values['stale']?.toLowerCase() == 'true',
    );
  }

  @override
  String toString() => 'DigestChallenge(realm: $realm)';
}

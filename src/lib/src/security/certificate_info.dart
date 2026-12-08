/// Details of a server certificate, for asking the user to trust it.
final class CertificateInfo {
  /// Creates certificate details.
  const new({
    required this.sha256,
    required this.subject,
    required this.issuer,
    this.validFrom,
    this.validUntil,
  });

  /// SHA-256 fingerprint of the DER encoding, upper-case hex with colons
  /// (`AB:CD:...`), as browsers and `openssl` show it.
  final String sha256;

  /// Subject, for example `CN=octopi.local`.
  final String subject;

  /// Issuer; equal to [subject] for self-signed certificates.
  final String issuer;

  /// Start of validity.
  final DateTime? validFrom;

  /// End of validity.
  final DateTime? validUntil;

  /// Whether the certificate is self-signed.
  bool get isSelfSigned => subject == issuer;

  @override
  String toString() => 'CertificateInfo($subject, $sha256)';
}

/// Normalizes a SHA-256 [fingerprint] to upper-case hex with colons.
///
/// Accepts hex with or without `:`, spaces or `-` separators. Throws a
/// [FormatException] if it is not 32 bytes of hex.
String normalizeSha256Fingerprint(String fingerprint) {
  final hex = fingerprint.replaceAll(RegExp(r'[\s:\-]'), '').toUpperCase();
  if (!RegExp(r'^[0-9A-F]{64}$').hasMatch(hex)) {
    throw const FormatException('Expected a SHA-256 fingerprint (64 hex)');
  }
  return [for (var i = 0; i < hex.length; i += 2) hex.substring(i, i + 2)]
      .join(':');
}

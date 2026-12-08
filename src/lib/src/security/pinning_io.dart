import 'dart:io';

import 'package:ar_rest_api_client/src/security/certificate_info.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Whether certificate pinning works on this platform.
const bool certificatePinningSupported = true;

/// SHA-256 fingerprint of [certificate] (`AB:CD:...`).
String sha256Of(X509Certificate certificate) =>
    normalizeSha256Fingerprint(sha256.convert(certificate.der).toString());

/// An [HttpClient] that additionally accepts the certificate with
/// [sha256Fingerprint] (for example a self-signed one). Certificates
/// signed by a trusted CA are accepted as usual; any other invalid
/// certificate is rejected.
HttpClient pinnedHttpClient(String sha256Fingerprint) {
  final pinned = normalizeSha256Fingerprint(sha256Fingerprint);
  return HttpClient()
    ..badCertificateCallback = (certificate, host, port) =>
        sha256Of(certificate) == pinned;
}

/// An `http` client for one server that trusts its pinned certificate.
http.Client createPinnedClient(String sha256Fingerprint) =>
    IOClient(pinnedHttpClient(sha256Fingerprint));

/// Connects to [uri] and returns its certificate without trusting it.
Future<CertificateInfo> fetchCertificate(
  Uri uri, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final port = uri.hasPort ? uri.port : 443;
  final socket = await SecureSocket.connect(
    uri.host,
    port,
    timeout: timeout,
    onBadCertificate: (_) => true,
  );
  try {
    final certificate = socket.peerCertificate;
    if (certificate == null) {
      throw const TlsException('Server sent no certificate');
    }
    return CertificateInfo(
      sha256: sha256Of(certificate),
      subject: certificate.subject,
      issuer: certificate.issuer,
      validFrom: certificate.startValidity,
      validUntil: certificate.endValidity,
    );
  } finally {
    socket.destroy();
  }
}

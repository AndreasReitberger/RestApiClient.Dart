import 'package:ar_rest_api_client/src/security/certificate_info.dart';
import 'package:http/http.dart' as http;

/// Whether certificate pinning works on this platform.
const bool certificatePinningSupported = false;

/// Browsers decide about certificates themselves; pinning is not
/// available on the web.
http.Client createPinnedClient(String sha256Fingerprint) =>
    throw UnsupportedError('Certificate pinning is not available on the web');

/// Browsers do not expose server certificates.
Future<CertificateInfo> fetchCertificate(
  Uri uri, {
  Duration timeout = const Duration(seconds: 10),
}) => throw UnsupportedError('Reading certificates is not available on web');

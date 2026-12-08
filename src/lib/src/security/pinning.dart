/// Certificate pinning for servers with self-signed certificates.
///
/// `createPinnedClient(fingerprint)` returns an `http.Client` for
/// `RestApiClient.httpClient` that accepts exactly the pinned certificate
/// in addition to CA-signed ones; there is no "trust all" option.
/// `fetchCertificate(uri)` reads a server's certificate so the app can show
/// its fingerprint and ask the user to trust it. Not available on the web
/// (`certificatePinningSupported` is `false` there).
library;

export 'package:ar_rest_api_client/src/security/certificate_info.dart';
export 'package:ar_rest_api_client/src/security/pinning_web.dart'
    if (dart.library.io) 'package:ar_rest_api_client/src/security/pinning_io.dart'
    show certificatePinningSupported, createPinnedClient, fetchCertificate;

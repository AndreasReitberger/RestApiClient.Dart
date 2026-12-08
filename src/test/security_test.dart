import 'dart:io';

import 'package:ar_rest_api_client/ar_rest_api_client.dart';
import 'package:test/test.dart';

const _certDir = 'test/fixtures/certs';

/// Fingerprint of the self-signed test certificate in [_certDir]
/// (`openssl x509 -in server_cert.pem -noout -fingerprint -sha256`).
const _fingerprint =
    'A2:BE:42:13:C6:2C:D0:C5:2A:23:34:52:F9:43:3C:09:'
    '6F:8D:4E:79:A2:EF:8A:9F:F5:21:79:06:6C:05:4F:9A';

void main() {
  group('LocalNetwork', () {
    test('accepts local hosts', () {
      for (final host in [
        'localhost',
        'octopi',
        'octopi.local',
        'printer.local.',
        'nas.home.arpa',
        '127.0.0.1',
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.254',
        '192.168.178.20',
        '169.254.10.1',
        '::1',
        '[::1]',
        'fd12:3456:789a::1',
        'fe80::1%en0',
        '::ffff:192.168.1.10',
      ]) {
        expect(LocalNetwork.isLocalHost(host), isTrue, reason: host);
      }
    });

    test('rejects public hosts', () {
      for (final host in [
        'api.lexware.io',
        'example.com',
        '8.8.8.8',
        '172.32.0.1',
        '192.169.0.1',
        '100.64.0.1',
        '2001:4860:4860::8888',
        '::ffff:8.8.8.8',
        '999.1.1.1',
        '',
      ]) {
        expect(LocalNetwork.isLocalHost(host), isFalse, reason: host);
      }
    });

    test('allows plain HTTP only locally', () {
      expect(LocalNetwork.allowsUri(Uri.parse('http://octopi.local')), isTrue);
      expect(LocalNetwork.allowsUri(Uri.parse('ws://10.0.0.5:7125')), isTrue);
      expect(LocalNetwork.allowsUri(Uri.parse('http://example.com')), isFalse);
      expect(LocalNetwork.allowsUri(Uri.parse('https://example.com')), isTrue);
      expect(LocalNetwork.allowsUri(Uri.parse('ftp://octopi.local')), isFalse);
    });
  });

  group('fingerprints', () {
    test('normalizes separators and case', () {
      final plain = _fingerprint.replaceAll(':', '').toLowerCase();
      expect(normalizeSha256Fingerprint(plain), _fingerprint);
      expect(
        normalizeSha256Fingerprint(_fingerprint.replaceAll(':', ' ')),
        _fingerprint,
      );
    });

    test('rejects other values', () {
      expect(() => normalizeSha256Fingerprint('AB:CD'), throwsFormatException);
      expect(() => normalizeSha256Fingerprint('Z' * 64), throwsFormatException);
    });
  });

  group('pinning', () {
    late HttpServer server;
    late Uri uri;

    setUp(() async {
      final context = SecurityContext()
        ..useCertificateChain('$_certDir/server_cert.pem')
        ..usePrivateKey('$_certDir/server_key.pem');
      server =
          (await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            context,
          ))..listen((request) async {
            if (WebSocketTransformer.isUpgradeRequest(request)) {
              final socket = await WebSocketTransformer.upgrade(request);
              socket.add('"pinned"');
              return;
            }
            request.response
              ..headers.contentType = ContentType.json
              ..write('{"ok": true}');
            await request.response.close();
          });
      uri = Uri.parse('https://127.0.0.1:${server.port}/');
    });

    tearDown(() => server.close(force: true));

    test('is supported on the VM', () {
      expect(certificatePinningSupported, isTrue);
    });

    test('reads the server certificate', () async {
      final info = await fetchCertificate(uri);
      expect(info.sha256, _fingerprint);
      expect(info.subject, contains('printer.local'));
      expect(info.isSelfSigned, isTrue);
      expect(info.validUntil!.isAfter(DateTime(2100)), isTrue);
    });

    test('a default client rejects the self-signed certificate', () async {
      final api = RestApiClient(baseUri: uri, retry: RetryPolicy.none);
      addTearDown(api.close);
      await expectLater(
        api.get('status'),
        throwsA(isA<RestUnreachableException>()),
      );
    });

    test('a pinned client accepts exactly that certificate', () async {
      final api = RestApiClient(
        baseUri: uri,
        httpClient: createPinnedClient(_fingerprint.toLowerCase()),
      );
      addTearDown(api.close);
      expect((await api.get('status')).ensureSuccess().json, {'ok': true});
    });

    test('a client pinned to another certificate rejects it', () async {
      final api = RestApiClient(
        baseUri: uri,
        retry: RetryPolicy.none,
        httpClient: createPinnedClient('00' * 32),
      );
      addTearDown(api.close);
      await expectLater(
        api.get('status'),
        throwsA(isA<RestUnreachableException>()),
      );
    });

    test('RestWebSocket trusts the pinned certificate', () async {
      final socket = RestWebSocket(
        uri: Uri.parse('wss://127.0.0.1:${server.port}/'),
        certificateSha256: _fingerprint,
        reconnect: ReconnectPolicy.none,
      );
      addTearDown(socket.close);
      final first = socket.json.first;
      await socket.connect();
      expect(await first, 'pinned');
    });

    test('RestWebSocket without pin rejects the certificate', () async {
      final socket = RestWebSocket(
        uri: Uri.parse('wss://127.0.0.1:${server.port}/'),
        reconnect: ReconnectPolicy.none,
      );
      addTearDown(socket.close);
      await expectLater(
        socket.connect(),
        throwsA(isA<RestUnreachableException>()),
      );
    });
  });
}

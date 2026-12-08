/// Rules for print servers and other devices in the local network.
///
/// Apps can allow plain `http://` only for local addresses and require
/// HTTPS (with a pinned certificate if self-signed) everywhere else.
abstract final class LocalNetwork {
  /// Whether [host] is a loopback, private or link-local address, or a
  /// local host name (`localhost`, `*.local`, `*.home.arpa`, or a name
  /// without dots such as `octopi`).
  static bool isLocalHost(String host) {
    var name = host.toLowerCase().trim();
    if (name.startsWith('[') && name.endsWith(']')) {
      name = name.substring(1, name.length - 1);
    }
    if (name.endsWith('.')) name = name.substring(0, name.length - 1);
    if (name.isEmpty) return false;

    final ipv4 = _parseIPv4(name);
    if (ipv4 != null) return _isLocalIPv4(ipv4);
    if (name.contains(':')) return _isLocalIPv6(name);

    return name == 'localhost' ||
        name.endsWith('.localhost') ||
        name.endsWith('.local') ||
        name.endsWith('.home.arpa') ||
        !name.contains('.');
  }

  /// Whether [uri] points to a local host, see [isLocalHost].
  static bool isLocalUri(Uri uri) => isLocalHost(uri.host);

  /// Whether [uri] may be used without TLS: `https`/`wss` always, `http`
  /// and `ws` only for local hosts.
  static bool allowsUri(Uri uri) => switch (uri.scheme) {
    'https' || 'wss' => true,
    'http' || 'ws' => isLocalUri(uri),
    _ => false,
  };

  static List<int>? _parseIPv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final bytes = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255 || part.isEmpty) {
        return null;
      }
      bytes.add(value);
    }
    return bytes;
  }

  static bool _isLocalIPv4(List<int> b) =>
      b[0] == 127 || // loopback
      b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254); // link-local

  static bool _isLocalIPv6(String host) {
    final zone = host.indexOf('%');
    final address = zone < 0 ? host : host.substring(0, zone);
    final List<int> bytes;
    try {
      bytes = Uri.parseIPv6Address(address);
    } on FormatException {
      return false;
    }
    final isLoopback = bytes.take(15).every((b) => b == 0) && bytes.last == 1;
    final isUniqueLocal = (bytes[0] & 0xfe) == 0xfc; // fc00::/7
    final isLinkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80;
    final isMappedIPv4 =
        bytes.take(10).every((b) => b == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff;
    if (isMappedIPv4) return _isLocalIPv4(bytes.sublist(12));
    return isLoopback || isUniqueLocal || isLinkLocal;
  }
}

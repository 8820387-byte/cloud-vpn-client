import 'dart:convert';

/// Build-time public values only. No override from remote config or device CPU.
String macUpdateConfig(
  String architecture,
  String channel,
  Map<String, String> environment,
) {
  if (!const {'arm64', 'amd64'}.contains(architecture) ||
      !const {'pre', 'stable'}.contains(channel)) {
    throw ArgumentError('Unsupported Mac architecture or release channel');
  }

  final prefix = channel == 'stable' ? 'CLOUD_MAC' : 'CLOUD_MAC_PRE';
  final key = (environment['${prefix}_UPDATE_PUBLIC_KEY'] ?? '').trim();
  final base = (environment['${prefix}_UPDATE_BASE_URL'] ?? '').trim();
  if (key.isEmpty && base.isEmpty) {
    // Replace a previous build's feed instead of inheriting its signing identity.
    return 'CLOUD_UPDATE_PUBLIC_KEY =\nCLOUD_UPDATE_FEED =\n';
  }
  if (!RegExp(r'^[A-Za-z0-9+/]{43}=$').hasMatch(key) ||
      base64Encode(base64Decode(key)) != key ||
      base64Decode(key).every((byte) => byte == 0)) {
    throw FormatException(
        'Expected a valid 32-byte Sparkle Ed25519 public key');
  }

  final root = base.replaceFirst(RegExp(r'/$'), '');
  final url = Uri.tryParse(root);
  if (url == null ||
      !RegExp(r'^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?(/[a-zA-Z0-9._~-]+)*$')
          .hasMatch(root) ||
      url.host.isEmpty ||
      url.port == 0 ||
      url.port > 65535 ||
      root.split('/').any((part) => part == '.' || part == '..')) {
    throw FormatException(
        'Set a trusted HTTPS base URL without credentials or query');
  }
  final feed = '$root/$architecture/appcast.xml';
  // Two adjacent slashes start comments in xcconfig, including in Base64.
  String escape(String value) => value.replaceAll('/', r'/$()');
  return 'CLOUD_UPDATE_PUBLIC_KEY = ${escape(key)}\n'
      'CLOUD_UPDATE_FEED = ${escape(feed)}\n';
}

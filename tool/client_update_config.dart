import 'package:pointycastle/export.dart' show ECCurve_secp256r1;

bool _validPublicKey(String key) {
  if (!RegExp(r'^04[0-9a-f]{128}$').hasMatch(key)) return false;
  // Round-trip through the library's compressed-point decoder, which
  // rejects invalid coordinates unlike its raw uncompressed constructor.
  try {
    final x = BigInt.parse(key.substring(2, 66), radix: 16);
    final y = BigInt.parse(key.substring(66), radix: 16);
    final point = ECCurve_secp256r1().curve.decompressPoint(y.isOdd ? 1 : 0, x);
    return point.x?.toBigInteger() == x && point.y?.toBigInteger() == y;
  } on ArgumentError {
    return false;
  }
}

/// Public settings passed through flutter_distributor to the Windows and
/// Android app. A build never borrows credentials from the other channel.
List<String> clientUpdateBuildArgs(
  String environment,
  Map<String, String> variables,
) {
  if (environment != 'stable' && environment != 'pre') {
    throw ArgumentError('Expected stable or pre environment');
  }
  final stable = environment == 'stable';
  final prefix = stable ? 'CLOUD_UPDATE' : 'CLOUD_PRE_UPDATE';
  final key = (variables['${prefix}_PUBKEY_HEX'] ?? '').trim().toLowerCase();
  final url = (variables['${prefix}_BASE_URL'] ?? '')
      .trim()
      .replaceFirst(RegExp(r'/$'), '');
  final args = [
    '--build-dart-define=CLOUD_UPDATE_CHANNEL=${stable ? 'stable' : 'test'}',
  ];
  // With no signing identity, the app can only offer legacy download guidance.
  if (key.isEmpty && url.isEmpty) return args;
  if (!_validPublicKey(key)) {
    throw FormatException(
        'Provide an uncompressed P-256 public key for $prefix');
  }
  // Keep arguments safe for the distributor's shell invocation. This is a
  // server root, not an API path, token, channel or release artifact.
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !RegExp(r'^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?(/[a-zA-Z0-9._~-]+)*$')
          .hasMatch(url) ||
      uri.host.isEmpty ||
      uri.port == 0 ||
      uri.port > 65535 ||
      url.split('/').any((part) => part == '..' || part == '.') ||
      uri.path.endsWith('/api/v1/check-update')) {
    throw FormatException('Provide a trusted HTTPS server root for $prefix');
  }
  return [
    ...args,
    '--build-dart-define=CLOUD_UPDATE_PUBKEY_HEX=$key',
    '--build-dart-define=CLOUD_UPDATE_BASE_URL=$url',
  ];
}

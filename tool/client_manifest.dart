// Offline release helper. The release system signs the canonical file separately.
// No private signing material is read by this tool.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_security.dart';
import 'client_update_config.dart';

Future<Map<String, dynamic>> prepareClientManifest(
  Map<String, dynamic> plan,
  Directory directory,
) async {
  final channel = plan['channel'];
  if (channel != 'stable' && channel != 'test') {
    throw const FormatException('Invalid channel');
  }
  final version = plan['latest_version'];
  final build = plan['build_number'];
  if (version is! String ||
      !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
      build is! int ||
      build < 1 ||
      build > 2100000000) {
    throw const FormatException('Invalid version or build');
  }
  final artifacts = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final row in plan['artifacts'] as List) {
    final platform = row['platform'] as String;
    final arch = row['arch'] as String;
    final kind = row['install_type'] as String;
    final extension = switch ((platform, kind)) {
      ('windows', 'portable') => '.zip',
      ('windows', 'installer') => '.exe',
      ('android', 'apk') => '.apk',
      _ => throw const FormatException('Unsupported platform or package'),
    };
    final arches = platform == 'windows'
        ? ['x64', 'arm64']
        : ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];
    if (!arches.contains(arch) || !seen.add('$platform/$arch/$kind')) {
      throw const FormatException('Unknown or duplicate package');
    }
    final url =
        UpdateSecurity.validateDownloadUri(row['download_url'] as String);
    final name = row['file'] as String;
    if (url.hasQuery ||
        url.hasFragment ||
        url.pathSegments.lastOrNull != name ||
        !RegExp(r'^[A-Za-z0-9_+.-]+$').hasMatch(name) ||
        !name.toLowerCase().endsWith(extension)) {
      throw const FormatException(
          'Use a permanent HTTPS URL matching the local file name');
    }
    final file = File.fromUri(directory.absolute.uri.resolve(name));
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() == 0) {
      throw const FormatException('Expected a regular non-empty package');
    }
    final cert = row['signing_cert_sha256'];
    if (platform == 'android' &&
        (cert is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(cert))) {
      throw const FormatException(
          'Missing Android signing certificate fingerprint');
    }
    artifacts.add({
      'platform': platform,
      'arch': arch,
      'install_type': kind,
      'channel': channel,
      'download_url': url.toString(),
      'size': await file.length(),
      'sha256': (await sha256.bind(file.openRead()).first).toString(),
      if (platform == 'android') 'signing_cert_sha256': cert,
    });
  }
  final manifest = <String, dynamic>{
    'manifest_version': 2,
    'channel': channel,
    'latest_version': version,
    'build_number': build,
    'force_update': false,
    'release_notes': plan['release_notes'] as String? ?? '',
    'artifacts': artifacts,
  };
  if (artifacts.isEmpty || SignedUpdateManifest.tryParse(manifest) == null) {
    throw const FormatException('Invalid manifest');
  }
  return manifest;
}

String attachClientSignature(
    String canonical, String signature, String publicKey) {
  final manifest = jsonDecode(canonical) as Map<String, dynamic>;
  if (SignedUpdateManifest.tryParse(manifest) == null ||
      UpdateSecurity.canonicalJsonEncode(manifest) != canonical ||
      !UpdateSecurity.verifyManifestSignature(
          manifestJson: manifest,
          signatureBase64: signature,
          publicKeyHex: publicKey)) {
    throw const FormatException('Invalid manifest or signature');
  }
  final result = jsonEncode({'manifest': manifest, 'signature': signature});
  if (utf8.encode(result).length > 1024 * 1024) {
    throw const FormatException('Oversized response');
  }
  return result;
}

Future<void> main(List<String> args) async {
  if (args.length != 3 && args.length != 4) {
    stderr.writeln(
        'prepare PLAN CANONICAL | verify CANONICAL SIGNATURE RESPONSE');
    exitCode = 64;
    return;
  }
  final input = File(args[1]);
  final output = File(args.last);
  final raw = await input.readAsString();
  final data = jsonDecode(raw) as Map<String, dynamic>;
  final String content;
  if (args.first == 'prepare' && args.length == 3) {
    content = UpdateSecurity.canonicalJsonEncode(
        await prepareClientManifest(data, input.parent));
  } else if (args.first == 'verify' && args.length == 4) {
    final stable = data['channel'] == 'stable';
    final env = Platform.environment;
    clientUpdateBuildArgs(stable ? 'stable' : 'pre', env);
    final key = env[stable
            ? 'CLOUD_UPDATE_PUBKEY_HEX'
            : 'CLOUD_PRE_UPDATE_PUBKEY_HEX'] ??
        '';
    content = attachClientSignature(
        raw, (await File(args[2]).readAsString()).trim(), key.trim());
  } else {
    throw const FormatException('Invalid command');
  }
  await output.create(exclusive: true);
  await output.writeAsString(content, flush: true);
}

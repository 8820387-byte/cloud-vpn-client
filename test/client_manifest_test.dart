import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_security.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/client_manifest.dart';

void main() {
  late Directory dir;
  late Map<String, dynamic> plan;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cloud-release-');
    await File.fromUri(dir.uri.resolve('Cloud.zip')).writeAsBytes([1, 2, 3, 4]);
    plan = {
      'channel': 'test',
      'latest_version': '2.6.3',
      'build_number': 2026121702,
      'release_notes': '更新检查',
      'artifacts': [
        {
          'file': 'Cloud.zip',
          'platform': 'windows',
          'arch': 'x64',
          'install_type': 'portable',
          'download_url': 'https://updates.example.org/Cloud.zip'
        }
      ]
    };
  });
  tearDown(() async => dir.delete(recursive: true));
  test(
      'offline release manifest can be signed externally and verified by the app',
      () async {
    final manifest = await prepareClientManifest(plan, dir);
    final canon = UpdateSecurity.canonicalJsonEncode(manifest);
    final key = UpdateSecurity.generateTestKeyPair();
    final signature =
        UpdateSecurity.signManifestJson(manifest, key.privateKeyHex);
    final response =
        jsonDecode(attachClientSignature(canon, signature, key.publicKeyHex));
    final parsed = SignedUpdateManifest.tryParse(response['manifest'])!;
    final package = UpdateSecurity.selectVerifiedArtifact(
        manifest: parsed,
        identity: const AppRuntimeIdentity(
            versionName: '2.6.2',
            buildNumber: 2026121701,
            platform: 'windows',
            arch: 'x64',
            channel: UpdateChannel.test,
            installType: UpdateInstallType.windowsPortable));
    await UpdateSecurity.verifyFileIntegrity(
        file: File.fromUri(dir.uri.resolve('Cloud.zip')),
        expectedSize: package.size,
        expectedSha256: package.sha256);
    expect(package.size, 4);
    expect(
        () => attachClientSignature(
            canon.replaceFirst('2.6.3', '2.6.4'), signature, key.publicKeyHex),
        throwsFormatException);
    expect(
        () => attachClientSignature(canon, signature,
            UpdateSecurity.generateTestKeyPair().publicKeyHex),
        throwsFormatException);
  });
  test(
      'release helper rejects duplicate targets, mismatched files and APKs missing signing identity',
      () async {
    final items = plan['artifacts'] as List;
    final first = items.single;
    items.add(first);
    await expectLater(prepareClientManifest(plan, dir), throwsFormatException);
    items.removeLast();
    first['file'] = '../Cloud.zip';
    await expectLater(prepareClientManifest(plan, dir), throwsFormatException);
    await File.fromUri(dir.uri.resolve('Cloud.apk')).writeAsBytes([1]);
    plan['artifacts'] = [
      {
        'file': 'Cloud.apk',
        'platform': 'android',
        'arch': 'arm64-v8a',
        'install_type': 'apk',
        'download_url': 'https://updates.example.org/Cloud.apk',
      }
    ];
    await expectLater(prepareClientManifest(plan, dir), throwsFormatException);
    plan['artifacts'][0]['signing_cert_sha256'] = 'a' * 64;
    expect((await prepareClientManifest(plan, dir))['artifacts'], hasLength(1));
  });
}

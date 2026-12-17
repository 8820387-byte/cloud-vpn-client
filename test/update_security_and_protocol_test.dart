import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/providers/update_check_provider.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_downloader.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_security.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/client_update_config.dart';
import '../tools/mock_update_server.dart';

void main() {
  const winPortableIdentity = AppRuntimeIdentity(
    versionName: '2.6.1',
    buildNumber: 2025091115,
    platform: 'windows',
    arch: 'x64',
    channel: UpdateChannel.stable,
    installType: UpdateInstallType.windowsPortable,
  );

  const androidStableIdentity = AppRuntimeIdentity(
    versionName: '2.6.1',
    buildNumber: 2025091115,
    platform: 'android',
    arch: 'arm64-v8a',
    channel: UpdateChannel.stable,
    installType: UpdateInstallType.androidApk,
    signingCertSha256:
        '0a32ac3a541541a0b0154b8232b911264becac91574ef7e5c68f6f991bd8f023',
  );

  test('更新参数按环境隔离，缺少配置、格式错误或命令行不安全时中止构建', () {
    final publicKey = UpdateSecurity.generateTestKeyPair().publicKeyHex;
    final inputs = {
      'CLOUD_UPDATE_PUBKEY_HEX': publicKey,
      'CLOUD_UPDATE_BASE_URL': 'https://releases.example.org/stable/',
    };
    expect(clientUpdateBuildArgs('pre', inputs),
        ['--build-dart-define=CLOUD_UPDATE_CHANNEL=test']);
    expect(clientUpdateBuildArgs('stable', inputs), [
      '--build-dart-define=CLOUD_UPDATE_CHANNEL=stable',
      '--build-dart-define=CLOUD_UPDATE_PUBKEY_HEX=$publicKey',
      '--build-dart-define=CLOUD_UPDATE_BASE_URL=https://releases.example.org/stable',
    ]);
    final preview = clientUpdateBuildArgs('pre', {
      ...inputs,
      'CLOUD_PRE_UPDATE_PUBKEY_HEX': publicKey,
      'CLOUD_PRE_UPDATE_BASE_URL': 'https://preview.example.org:8443',
    });
    expect(preview.first, endsWith('CHANNEL=test'));
    expect(preview.last, endsWith('https://preview.example.org:8443'));
    expect(() => clientUpdateBuildArgs('beta', inputs), throwsArgumentError);
    expect(
        () => clientUpdateBuildArgs('stable', {
              ...inputs,
              'CLOUD_UPDATE_PUBKEY_HEX': '04${'0' * 128}',
            }),
        throwsFormatException);
    expect(
        () => clientUpdateBuildArgs('stable', {
              'CLOUD_UPDATE_BASE_URL': 'https://releases.example.org',
            }),
        throwsFormatException);
    for (final url in [
      '',
      'http://example.org',
      'https://example.org/a b',
      'https://example.org/../test',
      'https://example.org/api/v1/check-update',
      'https://example.org/?channel=abc',
      'https://user@example.org/',
    ]) {
      expect(
          () => clientUpdateBuildArgs('stable', {
                ...inputs,
                'CLOUD_UPDATE_BASE_URL': url,
              }),
          throwsFormatException);
    }
  });

  test('按运行包 ABI 区分 Android 分包、Windows 和两种 Mac 芯片', () {
    for (final entry in {
      Abi.windowsArm64: 'arm64',
      Abi.windowsX64: 'x64',
      Abi.androidArm: 'armeabi-v7a',
      Abi.androidArm64: 'arm64-v8a',
      Abi.androidX64: 'x86_64',
      Abi.macosArm64: 'arm64',
      Abi.macosX64: 'x64',
    }.entries) {
      expect(UpdateService.architectureForAbi(entry.key), entry.value);
    }
  });

  test('拒绝重定向、越界下载、超大清单及旧协议跨站跳转，不接受未签名强制升级', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final base = 'http://127.0.0.1:${http.port}';
    var scenario = 'redirect';
    var followed = false;
    http.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/redirected') {
        followed = true;
      } else if (scenario == 'redirect') {
        response.statusCode = 302;
        response.headers.set(HttpHeaders.locationHeader, '$base/redirected');
      } else if (scenario == 'oversize') {
        response.write('x' * (1024 * 1024 + 1));
      } else {
        response.write(jsonEncode({
          'latest_version': '2.6.3',
          'update_available': true,
          'force_update': true,
          'download_url': scenario == 'cross'
              ? 'https://other.example.org/choose'
              : '$base/choose',
        }));
      }
      await response.close();
    });
    final service = UpdateService(
      urlsProvider: () async => [base],
      identityProvider: () async => winPortableIdentity,
      publicKeyHex: '',
      allowLoopbackHttp: true,
    );
    final downloader = UpdateDownloader(allowLoopbackHttp: true);
    final tempDir = await Directory.systemTemp.createTemp('cloud-update-test-');
    addTearDown(() => tempDir.delete(recursive: true));
    Future<File> download() => downloader.downloadAndVerify(
          artifact: UpdateArtifact(
            platform: 'windows',
            arch: 'x64',
            installType: UpdateInstallType.windowsInstaller,
            channel: UpdateChannel.stable,
            downloadUrl: '$base/file.exe',
            size: 1,
            sha256: 'a' * 64,
          ),
          updatesDir: tempDir,
        );
    await expectLater(
        service.checkForUpdates(),
        throwsA(isA<UpdateSecurityException>()
            .having((e) => e.code, 'code', 'HTTP_302')));
    await expectLater(download(), throwsA(isA<DioException>()));
    expect(followed, isFalse);
    scenario = 'cross';
    await expectLater(
        service.checkForUpdates(),
        throwsA(isA<UpdateSecurityException>()
            .having((e) => e.code, 'code', 'UNTRUSTED_LEGACY_URL')));
    scenario = 'force';
    expect((await service.checkForUpdates()).forceUpdate, isFalse);
    await expectLater(
        download(),
        throwsA(isA<UpdateSecurityException>()
            .having((e) => e.code, 'code', 'SIZE_MISMATCH')));
    expect(await tempDir.list().toList(), isEmpty);
    scenario = 'oversize';
    await expectLater(
        service.checkForUpdates(),
        throwsA(isA<UpdateSecurityException>()
            .having((e) => e.code, 'code', 'OVERSIZED_MANIFEST')));
  });

  group('旧协议兼容、防降级与错误隔离', () {
    late LocalMockUpdateServer server;

    setUp(() async {
      server = await LocalMockUpdateServer.start(scenario: 'v1_legacy_update');
    });

    tearDown(() async {
      await server.close();
    });

    test('签名源不可回退至未签名的旧协议', () async {
      final configured = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );
      await expectLater(
          configured.checkForUpdates(),
          throwsA(isA<UpdateSecurityException>()
              .having((e) => e.code, 'code', 'INVALID_SIGNATURE')));
    });

    test('旧协议能提示更新并标记为可信下载页引导，版本相同或更旧不提示', () async {
      final service = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: '',
        allowLoopbackHttp: true,
      );

      // 1. 有更新
      final hasUpdateRes = await service.checkForUpdatesWithFallback();
      expect(hasUpdateRes.hasUpdate, isTrue);
      expect(hasUpdateRes.isLegacyGuidance, isTrue);
      expect(hasUpdateRes.latestVersion, '2.6.2');
      expect(hasUpdateRes.forceUpdate, isFalse);
      expect(hasUpdateRes.updateUrl, contains('/downloads/choose'));

      // 2. 版本相同（即使服务端误传 update_available=true，也不提示）
      server.scenario = 'v1_same_version';
      final sameRes = await service.checkForUpdatesWithFallback();
      expect(sameRes.hasUpdate, isFalse);
      expect(sameRes.updateUrl, isEmpty);

      // 3. 版本更旧（即使服务端误传 update_available=true，也不提示）
      server.scenario = 'v1_older_version';
      final olderRes = await service.checkForUpdatesWithFallback();
      expect(olderRes.hasUpdate, isFalse);
      expect(olderRes.updateUrl, isEmpty);
    });

    test('主源 404/500 自动降级到备用源；失败后清空上一次下载地址不复用', () async {
      final badServer = await LocalMockUpdateServer.start(scenario: 'http_404');
      addTearDown(badServer.close);

      // 主源 404，备用源可用
      final fallbackService = UpdateService(
        urlsProvider: () async => [badServer.baseUrl, server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: '',
        allowLoopbackHttp: true,
      );
      final notifier = UpdateCheckNotifier(updateService: fallbackService);

      await notifier.checkForUpdates();
      expect(notifier.state.hasUpdate, isTrue);
      expect(notifier.state.updateUrl, isNotEmpty);
      expect(notifier.state.sourceUrl, server.baseUrl);

      // 随后全部源变为 500：必须报错且清空旧的 updateUrl/hasUpdate/artifact
      server.scenario = 'server_500';
      await notifier.checkForUpdates();
      expect(notifier.state.hasUpdate, isFalse);
      expect(notifier.state.updateUrl, isNull);
      expect(notifier.state.artifact, isNull);
      expect(notifier.state.error, contains('HTTP_500'));
    });

    test('处理超时、404、非法 JSON 响应时不崩溃并返回明确原因', () async {
      final fastTimeoutDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(milliseconds: 300),
          receiveTimeout: const Duration(milliseconds: 300),
          validateStatus: (s) => s != null && s < 600,
        ),
      );
      final service = UpdateService(
        dio: fastTimeoutDio,
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );

      server.scenario = 'http_404';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(predicate((e) => e.toString().contains('HTTP_404'))),
      );

      server.scenario = 'malformed_json';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(predicate((e) => e.toString().contains('INVALID_RESPONSE'))),
      );

      server.scenario = 'timeout';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(isA<DioException>()),
      );
    });
  });

  group('v2 清单安全验签、通道隔离、架构/安装方式匹配与防降级', () {
    late LocalMockUpdateServer server;

    setUp(() async {
      server = await LocalMockUpdateServer.start(scenario: 'v2_signed_update');
    });

    tearDown(() async {
      await server.close();
    });

    test('合法 ECDSA 签名清单匹配准确产物（Windows 便携版 / 安装版 / Android arm64）', () async {
      final portableService = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );
      final portableRes = await portableService.checkForUpdatesWithFallback();
      expect(portableRes.hasUpdate, isTrue);
      expect(portableRes.isLegacyGuidance, isFalse);
      expect(
          portableRes.artifact!.installType, UpdateInstallType.windowsPortable);
      expect(portableRes.artifact!.downloadUrl, endsWith('.zip'));

      final installerService = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => const AppRuntimeIdentity(
          versionName: '2.6.1',
          buildNumber: 2025091115,
          platform: 'windows',
          arch: 'x64',
          channel: UpdateChannel.stable,
          installType: UpdateInstallType.windowsInstaller,
        ),
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );
      final installerRes = await installerService.checkForUpdatesWithFallback();
      expect(installerRes.hasUpdate, isTrue);
      expect(installerRes.artifact!.installType,
          UpdateInstallType.windowsInstaller);
      expect(installerRes.artifact!.downloadUrl, endsWith('.exe'));

      final androidService = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => androidStableIdentity,
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );
      final androidRes = await androidService.checkForUpdatesWithFallback();
      expect(androidRes.hasUpdate, isTrue);
      expect(androidRes.artifact!.installType, UpdateInstallType.androidApk);
      expect(androidRes.artifact!.arch, 'arm64-v8a');
    });

    test('拒绝篡改清单、无效签名、测试包推送给正式通道、降级、错误架构与非 HTTPS 外网链接', () async {
      final service = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => winPortableIdentity,
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );

      // 篡改清单内容 -> 验签失败
      server.scenario = 'v2_bad_signature';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(predicate((e) => e.toString().contains('INVALID_SIGNATURE'))),
      );

      // 错误签名 -> 验签失败
      server.scenario = 'v2_corrupted_sig';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(predicate((e) => e.toString().contains('INVALID_SIGNATURE'))),
      );

      // 测试包推送给正式用户 -> 通道隔离拒绝
      server.scenario = 'v2_wrong_channel';
      await expectLater(
        service.checkForUpdatesWithFallback(),
        throwsA(predicate((e) => e.toString().contains('CHANNEL_MISMATCH'))),
      );

      // 降级或同 buildNumber -> 判定无更新
      server.scenario = 'v2_downgrade';
      expect((await service.checkForUpdatesWithFallback()).hasUpdate, isFalse);

      server.scenario = 'v2_same_build';
      expect((await service.checkForUpdatesWithFallback()).hasUpdate, isFalse);

      // 错误架构（如 x86_64 请求只有 arm64-v8a 的清单）-> 拒绝
      server.scenario = 'v2_signed_update';
      final wrongArchService = UpdateService(
        urlsProvider: () async => [server.baseUrl],
        identityProvider: () async => const AppRuntimeIdentity(
          versionName: '2.6.1',
          buildNumber: 2025091115,
          platform: 'android',
          arch: 'x86_64',
          channel: UpdateChannel.stable,
          installType: UpdateInstallType.androidApk,
        ),
        publicKeyHex: server.publicKeyHex,
        allowLoopbackHttp: true,
      );
      await expectLater(
        wrongArchService.checkForUpdatesWithFallback(),
        throwsA(
            predicate((e) => e.toString().contains('NO_MATCHING_ARTIFACT'))),
      );

      // 非 HTTPS 外网链接与含凭据链接直接拒绝
      expect(
        () =>
            UpdateSecurity.validateDownloadUri('http://cloud.ihezu.me/app.apk'),
        throwsA(predicate((e) => e.toString().contains('HTTPS_REQUIRED'))),
      );
      expect(
        () => UpdateSecurity.validateDownloadUri(
            'https://token:secret@cloud.ihezu.me/app.apk'),
        throwsA(predicate(
            (e) => e.toString().contains('URL_CREDENTIALS_FORBIDDEN'))),
      );
    });
  });
}

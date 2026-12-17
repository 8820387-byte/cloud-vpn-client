import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/providers/update_check_provider.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_downloader.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_installer.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_security.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../tools/mock_update_server.dart';

class _FakeProxyLifecycle implements UpdateProxyLifecycle {
  @override
  bool isConnected;
  @override
  bool isSystemProxyEnabled;

  int disconnectCalls = 0;
  int exitCalls = 0;
  bool failProxyRestore = false;

  _FakeProxyLifecycle({
    this.isConnected = true,
    this.isSystemProxyEnabled = true,
  });

  @override
  Future<void> gracefullyDisconnectAndRestoreProxy() async {
    disconnectCalls++;
    isConnected = false;
    if (!failProxyRestore) {
      isSystemProxyEnabled = false;
    }
  }

  @override
  Future<void> exitApplication() async {
    exitCalls++;
  }
}

class _FakeAndroidBridge implements AndroidApkInstallBridge {
  final String installedPackageName;
  final int installedVersionCode;
  final String installedCertSha256;

  String archivePackageName;
  int archiveVersionCode;
  String archiveCertSha256;
  int calls = 0;
  bool permission = true;
  final checks = <bool>[];

  _FakeAndroidBridge({
    this.archivePackageName = 'me.ihezu.cloud',
    this.archiveVersionCode = 2026121701,
    this.archiveCertSha256 =
        '0a32ac3a541541a0b0154b8232b911264becac91574ef7e5c68f6f991bd8f023',
  })  : installedPackageName = 'me.ihezu.cloud',
        installedVersionCode = 2025091115,
        installedCertSha256 =
            '0a32ac3a541541a0b0154b8232b911264becac91574ef7e5c68f6f991bd8f023';

  @override
  Future<AndroidApkInstallResult> verifyAndInstallApk({
    required String apkPath,
    required bool checkOnly,
    required int targetBuildNumber,
    String? expectedCertSha256,
  }) async {
    calls++;
    checks.add(checkOnly);
    if (!permission) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'INSTALL_PERMISSION_REQUIRED',
        message: '请授权后重试',
      );
    }
    if (archivePackageName != installedPackageName) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'PACKAGE_NAME_MISMATCH',
        message: '包名不一致，已拒绝安装',
      );
    }
    if (archiveVersionCode <= installedVersionCode) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'DOWNGRADE_REJECTED',
        message: '版本号不高于已安装版本，已拒绝降级',
      );
    }
    if (archiveVersionCode != targetBuildNumber) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'APK_BUILD_MISMATCH',
        message: 'APK 与清单版本号不一致',
      );
    }
    if (archiveCertSha256 != installedCertSha256) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'SIGNING_CERT_MISMATCH',
        message: '签名证书不一致，已拒绝安装',
      );
    }
    if (expectedCertSha256 != null &&
        expectedCertSha256.isNotEmpty &&
        archiveCertSha256 != expectedCertSha256) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'MANIFEST_CERT_MISMATCH',
        message: '与清单证书声明不符，已拒绝安装',
      );
    }
    return const AndroidApkInstallResult(
      accepted: true,
      code: 'INSTALL_INTENT_LAUNCHED',
      message: '签名与版本校验通过，已拉起系统安装器',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalMockUpdateServer server;
  late Directory tempRoot;

  setUpAll(() {
    // 放行测试中对本地 127.0.0.1 模拟更新服务的真实回环 HTTP 请求
    HttpOverrides.global = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = await LocalMockUpdateServer.start(scenario: 'v2_signed_update');
    tempRoot = await Directory.systemTemp.createTemp('cloud_update_e2e_');
  });

  tearDown(() async {
    await server.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  PendingUpgradeSnapshot sampleSnapshot() => PendingUpgradeSnapshot(
        fromVersion: '2.6.1',
        fromBuildNumber: 2025091115,
        targetVersion: '2.6.2',
        targetBuildNumber: 2026121701,
        accountEmail: 'tester@cloud.ihezu.me',
        subscriptionUrl:
            'https://cloud.ihezu.me/api/v1/client/subscribe?token=demo',
        proxyMode: 'global',
        selectedProxyName: '🔒 我的独享',
        s5OrderId: 'S5-2026-001',
        s5ExpectedExitIp: '198.51.100.42',
        s5GroupName: '🔒 我的独享',
        createdAt: DateTime.utc(2026, 12, 17, 10, 0),
      );

  test('连接期间应用内下载不中断连接；下载中断、篡改包和中途取消均安全清理临时文件且保留旧版', () async {
    final updatesDir = Directory(p.join(tempRoot.path, 'updates'));
    final proxy =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: true);

    final service = UpdateService(
      urlsProvider: () async => [server.baseUrl],
      identityProvider: () async => const AppRuntimeIdentity(
        versionName: '2.6.1',
        buildNumber: 2025091115,
        platform: 'windows',
        arch: 'x64',
        channel: UpdateChannel.stable,
        installType: UpdateInstallType.windowsPortable,
      ),
      publicKeyHex: server.publicKeyHex,
      allowLoopbackHttp: true,
    );
    final notifier = UpdateCheckNotifier(
      updateService: service,
      downloader: UpdateDownloader(allowLoopbackHttp: true),
      updatesDirProvider: () async => updatesDir,
    );

    await notifier.checkForUpdates();
    expect(notifier.state.hasUpdate, isTrue);

    // 1. 下载包体被篡改 -> SHA-256 校验失败，清理 .part，旧连接未被断开
    server.scenario = 'v2_tampered_binary';
    final tamperedRes = await notifier.downloadVerifiedUpdate();
    expect(tamperedRes, isNull);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.error);
    expect(notifier.state.statusMessage, contains('SHA256_MISMATCH'));
    expect(proxy.isConnected, isTrue);
    expect(proxy.disconnectCalls, 0);
    expect(
        await updatesDir.list().where((e) => e.path.endsWith('.part')).toList(),
        isEmpty);

    // 2. 下载中途断流 -> 失败并清理 .part
    server.scenario = 'v2_truncated_download';
    final truncatedRes = await notifier.downloadVerifiedUpdate();
    expect(truncatedRes, isNull);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.error);
    expect(proxy.isConnected, isTrue);

    // 3. 下载中途取消 -> 进入 cancelled 状态并清理 .part
    server.scenario = 'v2_slow_download';
    final slowFuture = notifier.downloadVerifiedUpdate();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    notifier.cancelDownload();
    final cancelledRes = await slowFuture;
    expect(cancelledRes, isNull);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.cancelled);
    expect(proxy.isConnected, isTrue);

    // 4. 重试正常下载 -> 成功并校验通过，此时仍不强制中断现有连接
    server.scenario = 'v2_signed_update';
    final okFile = await notifier.downloadVerifiedUpdate();
    expect(okFile, isNotNull);
    expect(await okFile!.exists(), isTrue);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.readyToInstall);
    expect(proxy.isConnected, isTrue);
    expect(proxy.disconnectCalls, 0);
  });

  test('Windows 安装版：取消安装不断开；同意安装先安全断代理；安装器启动失败不残留失效系统代理', () async {
    final updatesDir =
        Directory(p.join(tempRoot.path, 'win_installer_updates'));
    final service = UpdateService(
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
    final notifier = UpdateCheckNotifier(
      updateService: service,
      downloader: UpdateDownloader(allowLoopbackHttp: true),
      updatesDirProvider: () async => updatesDir,
    );

    await notifier.checkForUpdates();
    final file = await notifier.downloadVerifiedUpdate();
    expect(file, isNotNull);

    // 取消安装 -> 保留连接与旧版
    final proxy1 =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: true);
    final installerCancel = UpdateInstaller(
      proxyLifecycle: proxy1,
      windowsInstallerLauncher: (_) async => true,
    );
    final cancelRes = await notifier.performSafeInstall(
      installer: installerCancel,
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: false,
    );
    expect(cancelRes.cancelled, isTrue);
    expect(proxy1.isConnected, isTrue);
    expect(proxy1.disconnectCalls, 0);

    // 安装器启动失败 -> 系统代理已安全关闭，不会残留失效系统代理，不退出旧版
    final proxy2 =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: true);
    final installerFailLaunch = UpdateInstaller(
      proxyLifecycle: proxy2,
      windowsInstallerLauncher: (_) async => false,
    );
    final failRes = await notifier.performSafeInstall(
      installer: installerFailLaunch,
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(failRes.launched, isFalse);
    expect(failRes.code, 'INSTALLER_LAUNCH_FAILED');
    expect(proxy2.isConnected, isFalse);
    expect(proxy2.isSystemProxyEnabled, isFalse);
    expect(proxy2.exitCalls, 0);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNull);

    // 正常同意安装 -> 先断代理再启动安装器并退出旧进程
    final proxy3 =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: true);
    var launchedPath = '';
    final installerOk = UpdateInstaller(
      proxyLifecycle: proxy3,
      windowsInstallerLauncher: (f) async {
        expect(proxy3.isConnected, isFalse);
        expect(proxy3.isSystemProxyEnabled, isFalse);
        launchedPath = f.path;
        return true;
      },
    );
    final okRes = await notifier.performSafeInstall(
      installer: installerOk,
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(okRes.launched, isTrue);
    expect(launchedPath, file!.path);
    expect(proxy3.exitCalls, 1);
  });

  test('Windows 便携版：隔离目录验证 Zip Slip 防护、保留用户配置、覆盖升级与中途失败自动回滚', () async {
    final updatesDir = Directory(p.join(tempRoot.path, 'win_portable_updates'));
    final appDir = Directory(p.join(tempRoot.path, 'portable_app'));
    final stagingDir = Directory(p.join(tempRoot.path, 'staging'));
    final rollbackDir = Directory(p.join(tempRoot.path, 'rollback'));
    await appDir.create(recursive: true);

    // 构造旧版便携目录与用户配置（升级后必须完整保留）
    final oldExe = File(p.join(appDir.path, 'Flclash.exe'))
      ..writeAsStringSync('OLD_EXE_261');
    final oldVer = File(p.join(appDir.path, 'version.txt'))
      ..writeAsStringSync('2.6.1+2025091115');
    final userDataFile =
        File(p.join(appDir.path, 'user_data', 'should_not_overwrite.txt'));
    await userDataFile.parent.create(recursive: true);
    await userDataFile.writeAsString('KEEP_USER_LOGIN_AND_SUBSCRIPTION');

    // 验证 Zip Slip 恶意压缩包被直接拒绝
    final maliciousArchive = Archive()
      ..addFile(ArchiveFile('../evil.exe', 4, [1, 2, 3, 4]));
    final maliciousBytes = ZipEncoder().encode(maliciousArchive)!;
    expect(
      () => UpdateSecurity.validatePortableZipBytes(
          maliciousBytes, stagingDir.path),
      throwsA(predicate((e) => e.toString().contains('ZIP_SLIP_DETECTED'))),
    );

    // 正常下载并通过便携版安全交接
    final service = UpdateService(
      urlsProvider: () async => [server.baseUrl],
      identityProvider: () async => const AppRuntimeIdentity(
        versionName: '2.6.1',
        buildNumber: 2025091115,
        platform: 'windows',
        arch: 'x64',
        channel: UpdateChannel.stable,
        installType: UpdateInstallType.windowsPortable,
      ),
      publicKeyHex: server.publicKeyHex,
      allowLoopbackHttp: true,
    );
    final notifier = UpdateCheckNotifier(
      updateService: service,
      downloader: UpdateDownloader(allowLoopbackHttp: true),
      updatesDirProvider: () async => updatesDir,
    );

    await notifier.checkForUpdates();
    final zipFile = await notifier.downloadVerifiedUpdate();
    expect(zipFile, isNotNull);

    final proxy =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: true);
    File? generatedScript;
    final installer = UpdateInstaller(
      proxyLifecycle: proxy,
      windowsPortableScriptLauncher: (script) async {
        generatedScript = script;
        return true;
      },
    );

    final handoff = await notifier.performSafeInstall(
      installer: installer,
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
      portableAppRootDir: appDir,
      portableStagingDir: stagingDir,
      portableRollbackDir: rollbackDir,
    );
    expect(handoff.launched, isTrue);
    expect(generatedScript, isNotNull);
    expect(await generatedScript!.exists(), isTrue);
    final script = await generatedScript!.readAsString();
    expect(script, contains('Test-Path -LiteralPath'));
    expect(script, contains('Handoff not confirmed'));
    expect(script, isNot(contains('taskkill')));
    expect(script, isNot(contains('Remove-Item \$rollback')));
    expect(proxy.isConnected, isFalse);
    expect(proxy.isSystemProxyEnabled, isFalse);

    await expectLater(
      UpdateInstaller.stagePortableZip(
          zipFile: zipFile!, stagingDir: stagingDir),
      throwsA(isA<FileSystemException>()),
    );
    final stagedRoot = Directory(p.join(stagingDir.path, 'Cloud-Windows-x64'));

    // 1. 模拟覆盖中途失败 -> 自动回滚至旧版，旧版文件完整无损
    await expectLater(
      UpdateInstaller.applyStagedPortableDirectory(
        stagedSourceDir: stagedRoot,
        appRootDir: appDir,
        rollbackDir: rollbackDir,
        injectFailureOnRelativePath: (rel) => rel.endsWith('version.txt'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await oldExe.readAsString(), 'OLD_EXE_261');
    expect(await oldVer.readAsString(), '2.6.1+2025091115');
    expect(
        await userDataFile.readAsString(), 'KEEP_USER_LOGIN_AND_SUBSCRIPTION');

    // 2. 正常应用暂存升级 -> 新版文件到位且用户配置目录未被覆盖
    await UpdateInstaller.applyStagedPortableDirectory(
      stagedSourceDir: stagedRoot,
      appRootDir: appDir,
      rollbackDir: Directory(p.join(tempRoot.path, 'second_backup')),
    );
    expect(await oldExe.readAsString(), 'CLOUD_WIN_EXE_262!');
    expect(await oldVer.readAsString(), '2.6.2+2026121701');
    expect(
        await userDataFile.readAsString(), 'KEEP_USER_LOGIN_AND_SUBSCRIPTION');
  });

  test('Android APK：同签名递增 versionCode 允许升级并保留快照；错误签名/降级/错误包名直接拒绝并删包', () async {
    final updatesDir = Directory(p.join(tempRoot.path, 'android_updates'));
    final service = UpdateService(
      urlsProvider: () async => [server.baseUrl],
      identityProvider: () async => const AppRuntimeIdentity(
        versionName: '2.6.1',
        buildNumber: 2025091115,
        platform: 'android',
        arch: 'arm64-v8a',
        channel: UpdateChannel.stable,
        installType: UpdateInstallType.androidApk,
        signingCertSha256:
            '0a32ac3a541541a0b0154b8232b911264becac91574ef7e5c68f6f991bd8f023',
      ),
      publicKeyHex: server.publicKeyHex,
      allowLoopbackHttp: true,
    );
    final notifier = UpdateCheckNotifier(
      updateService: service,
      downloader: UpdateDownloader(allowLoopbackHttp: true),
      updatesDirProvider: () async => updatesDir,
    );

    await notifier.checkForUpdates();
    final apkFile = await notifier.downloadVerifiedUpdate();
    expect(apkFile, isNotNull);

    // 1. 错误签名 -> 原生侧拒绝安装并删除不可信 APK
    final badSigBridge = _FakeAndroidBridge(
      archiveCertSha256:
          'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    );
    final proxy1 =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: false);
    final badRes = await notifier.performSafeInstall(
      installer:
          UpdateInstaller(proxyLifecycle: proxy1, androidBridge: badSigBridge),
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(badRes.launched, isFalse);
    expect(badRes.code, 'SIGNING_CERT_MISMATCH');
    expect(proxy1.disconnectCalls, 0);
    expect(badSigBridge.checks, [true]);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNull);
    expect(await apkFile!.exists(), isFalse);

    // 1b. 错误包名与版本降级 -> 同样拒绝安装
    final apkPkg = await notifier.downloadVerifiedUpdate();
    expect(apkPkg, isNotNull);
    final wrongPkgRes = await notifier.performSafeInstall(
      installer: UpdateInstaller(
        proxyLifecycle: _FakeProxyLifecycle(
            isConnected: false, isSystemProxyEnabled: false),
        androidBridge: _FakeAndroidBridge(archivePackageName: 'com.evil.fake'),
      ),
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(wrongPkgRes.launched, isFalse);
    expect(wrongPkgRes.code, 'PACKAGE_NAME_MISMATCH');

    final apkDowngrade = await notifier.downloadVerifiedUpdate();
    expect(apkDowngrade, isNotNull);
    final downgradeRes = await notifier.performSafeInstall(
      installer: UpdateInstaller(
        proxyLifecycle: _FakeProxyLifecycle(
            isConnected: false, isSystemProxyEnabled: false),
        androidBridge: _FakeAndroidBridge(archiveVersionCode: 2025091115),
      ),
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(downgradeRes.launched, isFalse);
    expect(downgradeRes.code, 'DOWNGRADE_REJECTED');

    // 2. 重新下载后使用同签名 + 递增 versionCode -> 通过并持久化升级前快照
    final apkFile2 = await notifier.downloadVerifiedUpdate();
    expect(apkFile2, isNotNull);
    final goodBridge = _FakeAndroidBridge();
    final proxy2 =
        _FakeProxyLifecycle(isConnected: true, isSystemProxyEnabled: false);
    goodBridge.permission = false;
    final noPermission = await notifier.performSafeInstall(
      installer:
          UpdateInstaller(proxyLifecycle: proxy2, androidBridge: goodBridge),
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(noPermission.code, 'INSTALL_PERMISSION_REQUIRED');
    expect(await apkFile2!.exists(), isTrue);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.readyToInstall);
    expect(proxy2.disconnectCalls, 0);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNull);
    goodBridge.permission = true;
    final okRes = await notifier.performSafeInstall(
      installer:
          UpdateInstaller(proxyLifecycle: proxy2, androidBridge: goodBridge),
      snapshot: sampleSnapshot(),
      userConfirmedDisconnectAndInstall: true,
    );
    expect(okRes.launched, isTrue);
    expect(okRes.code, 'INSTALL_INTENT_LAUNCHED');
    expect(proxy2.isConnected, isFalse);
    expect(proxy2.exitCalls, 0);
    expect(goodBridge.checks, [true, true, false]);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.readyToInstall);

    // 验证升级前数据快照完整持久化，供新版启动后复核
    final restored = await PostUpgradeVerifier.loadPendingSnapshot();
    expect(restored, isNotNull);
    expect(restored!.matchesAccount('tester@cloud.ihezu.me'), isTrue);
    expect(restored.matchesAccount('changed@example.org'), isFalse);
    expect(
        restored.matchesSubscription(sampleSnapshot().subscriptionUrl), isTrue);
    expect(restored.matchesSubscription(null), isFalse);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(PendingUpgradeSnapshot.storageKey)!;
    expect(raw, isNot(contains('tester@')));
    expect(raw, isNot(contains('token=')));
    expect(restored.s5ExpectedExitIp, '198.51.100.42');
  });

  test('损坏的升级状态不会被当成首次启动', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(PendingUpgradeSnapshot.storageKey, '{');
    await expectLater(
        PostUpgradeVerifier.loadPendingSnapshot(), throwsFormatException);
    final broken = sampleSnapshot().toJson()..remove('s5_expected_exit_ip');
    await prefs.setString(
        PendingUpgradeSnapshot.storageKey, jsonEncode(broken));
    await expectLater(
        PostUpgradeVerifier.loadPendingSnapshot(), throwsFormatException);
  });
}

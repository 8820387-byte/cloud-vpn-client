import 'dart:io';

import 'package:fl_clash/clash/clash.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/state.dart';

import 'update_installer.dart';

/// 生产环境代理生命周期桥接：优雅停止内核、TUN 与系统代理，不强杀残留失效代理
class RuntimeUpdateProxyLifecycle implements UpdateProxyLifecycle {
  bool _systemProxyActive = false;

  @override
  bool get isConnected => globalState.isStart;

  @override
  bool get isSystemProxyEnabled => _systemProxyActive;

  @override
  Future<void> gracefullyDisconnectAndRestoreProxy() async {
    final connected = globalState.isStart;
    _systemProxyActive = Platform.isWindows &&
        connected &&
        globalState.config.networkProps.systemProxy;
    if (!await preferences.saveConfig(globalState.config)) {
      throw StateError('升级前无法保存客户端配置');
    }
    if (connected) await globalState.appController.updateStatus(false);
    if (_systemProxyActive) {
      _systemProxyActive = await proxy?.stopProxy() != true;
    }
  }

  @override
  Future<void> exitApplication() async {
    // Keep the running core available until Windows accepts the handoff.
    // Android may cancel in its system installer and never calls this method.
    await clashCore.shutdown();
    await clashService?.destroy();
    await system.exit();
  }
}

/// 生产环境 Android 原生 APK 验签与 FileProvider 安装桥接
class RuntimeAndroidApkInstallBridge implements AndroidApkInstallBridge {
  @override
  Future<AndroidApkInstallResult> verifyAndInstallApk({
    required String apkPath,
    required bool checkOnly,
    required int targetBuildNumber,
    String? expectedCertSha256,
  }) async {
    final nativeApp = app;
    if (nativeApp == null) {
      return const AndroidApkInstallResult(
        accepted: false,
        code: 'ANDROID_ONLY',
        message: '仅 Android 平台支持 APK 原生安装',
      );
    }

    final raw = await nativeApp.verifyAndInstallApk(
      apkPath: apkPath,
      checkOnly: checkOnly,
      targetBuildNumber: targetBuildNumber,
      expectedCertSha256: expectedCertSha256,
    );
    return AndroidApkInstallResult(
      accepted: raw['accepted'] == true,
      code: raw['code']?.toString() ?? 'UNKNOWN',
      message: raw['message']?.toString() ?? '未知安装结果',
    );
  }
}

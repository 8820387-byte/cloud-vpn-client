import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/models/common.dart' show Group;
import 'package:fl_clash/xboard/features/s5/s5_guard.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/update_models.dart';
import 'update_security.dart';

/// 代理与系统网络生命周期抽象：确保下载期间不中断，安装前先优雅关闭代理且失败不残留失效系统代理
abstract class UpdateProxyLifecycle {
  bool get isConnected;
  bool get isSystemProxyEnabled;

  /// 安全停止内核、TUN 与系统代理，并持久化登录/订阅/模式配置
  Future<void> gracefullyDisconnectAndRestoreProxy();

  /// 退出当前应用进程（供外部安装器或便携版交接脚本接管）
  Future<void> exitApplication();
}

/// Android 原生 APK 校验与 FileProvider 安装桥接
abstract class AndroidApkInstallBridge {
  Future<AndroidApkInstallResult> verifyAndInstallApk({
    required String apkPath,
    required bool checkOnly,
    required int targetBuildNumber,
    String? expectedCertSha256,
  });
}

class AndroidApkInstallResult {
  final bool accepted;
  final String code;
  final String message;

  const AndroidApkInstallResult({
    required this.accepted,
    required this.code,
    required this.message,
  });
}

class UpdateInstallResult {
  final bool launched;
  final bool cancelled;
  final String code;
  final String message;
  final String? handoffScriptPath;

  const UpdateInstallResult({
    required this.launched,
    this.cancelled = false,
    required this.code,
    required this.message,
    this.handoffScriptPath,
  });
}

typedef WindowsInstallerLauncher = Future<bool> Function(File installerFile);
typedef WindowsPortableScriptLauncher = Future<bool> Function(File scriptFile);

class UpdateInstaller {
  final UpdateProxyLifecycle proxyLifecycle;
  final AndroidApkInstallBridge? androidBridge;
  final WindowsInstallerLauncher? windowsInstallerLauncher;
  final WindowsPortableScriptLauncher? windowsPortableScriptLauncher;

  UpdateInstaller({
    required this.proxyLifecycle,
    this.androidBridge,
    this.windowsInstallerLauncher,
    this.windowsPortableScriptLauncher,
  });

  Future<UpdateInstallResult> _handoff(
    PendingUpgradeSnapshot snapshot,
    Future<UpdateInstallResult> Function() launch, {
    required bool exitAfterLaunch,
  }) async {
    await PostUpgradeVerifier.savePendingSnapshot(snapshot);
    UpdateInstallResult? result;
    try {
      await proxyLifecycle.gracefullyDisconnectAndRestoreProxy();
      if (proxyLifecycle.isConnected || proxyLifecycle.isSystemProxyEnabled) {
        return const UpdateInstallResult(
          launched: false,
          code: 'PROXY_RESTORE_FAILED',
          message: '连接或系统代理尚未安全关闭，已中止安装',
        );
      }
      result = await launch();
    } finally {
      if (result?.launched != true) {
        await PostUpgradeVerifier.clearPendingSnapshot();
      }
    }
    if (result.launched && exitAfterLaunch) {
      await proxyLifecycle.exitApplication();
    }
    return result;
  }

  /// Windows 安装版安全交接：
  /// 1. 再次校验安装包完整性
  /// 2. 需用户同意后才优雅断开连接并恢复系统代理（连接中下载不中断）
  /// 3. 启动安装器失败时不留下失效系统代理，允许继续使用旧版
  Future<UpdateInstallResult> installWindowsInstaller({
    required File installerFile,
    required UpdateArtifact artifact,
    required PendingUpgradeSnapshot snapshot,
    required bool userConfirmedDisconnectAndInstall,
  }) async {
    if (!userConfirmedDisconnectAndInstall) {
      return const UpdateInstallResult(
        launched: false,
        cancelled: true,
        code: 'USER_CANCELLED',
        message: '已取消安装，当前连接与旧版客户端保持不变',
      );
    }

    await UpdateSecurity.verifyFileIntegrity(
      file: installerFile,
      expectedSize: artifact.size,
      expectedSha256: artifact.sha256,
    );

    return _handoff(snapshot, () async {
      final launcher =
          windowsInstallerLauncher ?? _defaultLaunchWindowsInstaller;
      bool started = false;
      try {
        started = await launcher(installerFile);
      } catch (_) {
        started = false;
      }

      if (!started) {
        // 确保安装器启动失败后不留下失效系统代理
        if (proxyLifecycle.isSystemProxyEnabled) {
          await proxyLifecycle.gracefullyDisconnectAndRestoreProxy();
        }
        return const UpdateInstallResult(
          launched: false,
          code: 'INSTALLER_LAUNCH_FAILED',
          message: '无法启动安装程序，已保持系统代理关闭，您可继续使用当前版本',
        );
      }

      return const UpdateInstallResult(
        launched: true,
        code: 'INSTALLER_LAUNCHED',
        message: '已安全断开代理并启动新版安装向导',
      );
    }, exitAfterLaunch: true);
  }

  /// Windows 便携版安全交接：
  /// 1. 校验 ZIP 完整性与 Zip Slip 路径穿越防护
  /// 2. 解压到独立暂存目录
  /// 3. 生成带 PID 等待、备份回滚与保留数据目录的升级脚本，优雅断开代理后交接
  Future<UpdateInstallResult> installWindowsPortable({
    required File zipFile,
    required UpdateArtifact artifact,
    required Directory appRootDir,
    required Directory stagingDir,
    required Directory rollbackDir,
    required PendingUpgradeSnapshot snapshot,
    required bool userConfirmedDisconnectAndInstall,
    int? currentPid,
    String executableName = 'Flclash.exe',
  }) async {
    if (!userConfirmedDisconnectAndInstall) {
      return const UpdateInstallResult(
        launched: false,
        cancelled: true,
        code: 'USER_CANCELLED',
        message: '已取消便携版升级，当前连接与旧版保持不变',
      );
    }

    await UpdateSecurity.verifyFileIntegrity(
      file: zipFile,
      expectedSize: artifact.size,
      expectedSha256: artifact.sha256,
    );

    final extractedRoot = await stagePortableZip(
      zipFile: zipFile,
      stagingDir: stagingDir,
    );
    if (p.basename(executableName) != executableName ||
        !executableName.toLowerCase().endsWith('.exe') ||
        !await File(p.join(extractedRoot.path, executableName)).exists()) {
      throw const FormatException('便携版缺少当前应用的可执行文件');
    }

    final scriptFile = await writePortableHandoffScript(
      scriptDir: stagingDir.parent,
      stagedSourceDir: extractedRoot,
      appRootDir: appRootDir,
      rollbackDir: rollbackDir,
      waitPid: currentPid ?? pid,
      executableName: executableName,
    );

    return _handoff(snapshot, () async {
      final launcher =
          windowsPortableScriptLauncher ?? _defaultLaunchPortableScript;
      bool started = false;
      try {
        started = await launcher(scriptFile);
      } catch (_) {
        started = false;
      }

      if (!started) {
        return UpdateInstallResult(
          launched: false,
          code: 'HANDOFF_LAUNCH_FAILED',
          message: '未能启动便携版升级，旧版目录未改动。若系统限制脚本运行，请手动解压新版到独立目录。',
          handoffScriptPath: scriptFile.path,
        );
      }

      return UpdateInstallResult(
        launched: true,
        code: 'PORTABLE_HANDOFF_LAUNCHED',
        message: '已安全断开代理并启动便携版更新交接',
        handoffScriptPath: scriptFile.path,
      );
    }, exitAfterLaunch: true);
  }

  /// 解压便携版 ZIP 到独立暂存目录（含 Zip Slip 防护与单层包装目录识别）
  static Future<Directory> stagePortableZip({
    required File zipFile,
    required Directory stagingDir,
  }) async {
    final bytes = await zipFile.readAsBytes();
    final archive =
        UpdateSecurity.validatePortableZipBytes(bytes, stagingDir.path);

    if (await FileSystemEntity.type(stagingDir.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException('便携版暂存目录已存在，请重新发起升级');
    }
    await stagingDir.create(recursive: true);

    for (final entry in archive) {
      final normalizedName = entry.name.replaceAll('\\', '/');
      final segments =
          normalizedName.replaceFirst(RegExp(r'/$'), '').split('/');
      if (entry.isSymbolicLink ||
          segments.any((name) =>
              name.isEmpty ||
              name.endsWith('.') ||
              name.endsWith(' ') ||
              RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(name) ||
              RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
                      caseSensitive: false)
                  .hasMatch(name))) {
        throw const FormatException('压缩包包含不支持的 Windows 路径');
      }
      final outPath = p.join(stagingDir.path, normalizedName);
      if (entry.isFile) {
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(entry.content as List<int>, flush: true);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }

    // 如果压缩包顶层仅包含一个子目录，则返回该子目录作为真正文件根
    final children = await stagingDir.list().toList();
    if (children.length == 1 && children.first is Directory) {
      return children.first as Directory;
    }
    return stagingDir;
  }

  /// 在独立沙箱目录执行便携版替换（备份旧文件 -> 覆盖新文件 -> 保留用户配置 -> 失败自动回滚）
  static Future<void> applyStagedPortableDirectory({
    required Directory stagedSourceDir,
    required Directory appRootDir,
    required Directory rollbackDir,
    Set<String> preserveTopLevelNames = const {
      'user_data',
      'profiles',
      'config.json'
    },
    bool Function(String relativePath)? injectFailureOnRelativePath,
  }) async {
    if (await FileSystemEntity.type(rollbackDir.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FileSystemException('备份目录已存在');
    }
    await rollbackDir.create(recursive: true);

    final copiedNewPaths = <String>[];
    final backedUpRelativePaths = <String>[];

    try {
      await for (final entity
          in stagedSourceDir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: stagedSourceDir.path);
        final topSegment = p.split(rel).first.toLowerCase();
        if (preserveTopLevelNames
            .map((e) => e.toLowerCase())
            .contains(topSegment)) {
          continue;
        }

        final targetFile = File(p.join(appRootDir.path, rel));
        if (await targetFile.exists()) {
          final backupFile = File(p.join(rollbackDir.path, rel));
          await backupFile.parent.create(recursive: true);
          await targetFile.copy(backupFile.path);
          backedUpRelativePaths.add(rel);
        } else {
          copiedNewPaths.add(rel);
        }

        if (injectFailureOnRelativePath != null &&
            injectFailureOnRelativePath(rel)) {
          throw FileSystemException('模拟便携版替换失败', targetFile.path);
        }

        await targetFile.parent.create(recursive: true);
        await entity.copy(targetFile.path);
      }
    } catch (_) {
      // 自动回滚：删除新增文件并恢复所有已备份旧文件
      for (final rel in copiedNewPaths) {
        final f = File(p.join(appRootDir.path, rel));
        if (await f.exists()) {
          await f.delete();
        }
      }
      for (final rel in backedUpRelativePaths) {
        final backupFile = File(p.join(rollbackDir.path, rel));
        final targetFile = File(p.join(appRootDir.path, rel));
        if (await backupFile.exists()) {
          await targetFile.parent.create(recursive: true);
          await backupFile.copy(targetFile.path);
        }
      }
      rethrow;
    }
  }

  /// 生成 Windows 便携版 PowerShell 安全交接脚本（等待原 PID 退出 -> 备份 -> 替换 -> 失败回滚 -> 拉起新版）
  static Future<File> writePortableHandoffScript({
    required Directory scriptDir,
    required Directory stagedSourceDir,
    required Directory appRootDir,
    required Directory rollbackDir,
    required int waitPid,
    required String executableName,
  }) async {
    await scriptDir.create(recursive: true);
    final scriptFile =
        File(p.join(scriptDir.path, 'apply_portable_update.ps1'));
    final content = '''
param()
\$ErrorActionPreference = 'Stop'
\$waitPid = $waitPid
\$src = '${stagedSourceDir.path.replaceAll("'", "''")}'
\$dst = '${appRootDir.path.replaceAll("'", "''")}'
\$rollback = '${rollbackDir.path.replaceAll("'", "''")}'
\$exe = '${executableName.replaceAll("'", "''")}'

\$launchPath = Join-Path \$dst \$exe
if (!(Test-Path -LiteralPath \$launchPath -PathType Leaf) -or
    !(Test-Path -LiteralPath (Join-Path \$src \$exe) -PathType Leaf) -or
    (Test-Path -LiteralPath \$rollback)) {
    throw 'Invalid upgrade directories'
}
[IO.Directory]::CreateDirectory(\$rollback) | Out-Null
# Never replace files unless the current app explicitly accepts this handoff.
[IO.File]::WriteAllText((Join-Path \$PSScriptRoot 'ready'), 'ready')
for (\$i = 0; \$i -lt 100; \$i++) {
    if (Test-Path -LiteralPath (Join-Path \$PSScriptRoot 'confirmed')) { break }
    Start-Sleep -Milliseconds 100
}
if (\$i -eq 100) { throw 'Handoff not confirmed' }
# 等待旧进程正常退出并释放文件句柄（最多 30 秒，绝不强杀无关进程）
for (\$i = 0; \$i -lt 60; \$i++) {
    \$proc = Get-Process -Id \$waitPid -ErrorAction SilentlyContinue
    if (\$null -eq \$proc) { break }
    Start-Sleep -Milliseconds 500
}
if (\$null -ne (Get-Process -Id \$waitPid -ErrorAction SilentlyContinue)) {
    throw "旧进程未能及时退出，已中止替换以保护数据"
}

\$preserve = @('user_data', 'profiles', 'config.json')
\$backedUp = @()
\$added = @()

try {
    Get-ChildItem -LiteralPath \$src -Recurse -File -Force | ForEach-Object {
        \$rel = \$_.FullName.Substring(\$src.Length).TrimStart('\\', '/')
        \$top = (\$rel -split '[\\\\/]')[0].ToLower()
        if (\$preserve -contains \$top) { return }
        \$target = \$dst
        foreach (\$part in (\$rel -split '[\\\\/]')) {
            if (\$part -in @('', '.', '..') -or \$part.Contains(':')) { throw 'Invalid path' }
            \$target = Join-Path \$target \$part
            if ((Test-Path -LiteralPath \$target) -and
                ((Get-Item -LiteralPath \$target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Unsafe reparse point'
            }
        }
        if (Test-Path -LiteralPath \$target) {
            if (!(Test-Path -LiteralPath \$target -PathType Leaf)) { throw 'Expected a file' }
            \$bak = Join-Path \$rollback \$rel
            \$bakDir = Split-Path \$bak -Parent
            [IO.Directory]::CreateDirectory(\$bakDir) | Out-Null
            Copy-Item -LiteralPath \$target -Destination \$bak -Force
            \$backedUp += \$rel
        } else {
            \$added += \$rel
        }
        \$targetDir = Split-Path \$target -Parent
        [IO.Directory]::CreateDirectory(\$targetDir) | Out-Null
        Copy-Item -LiteralPath \$_.FullName -Destination \$target -Force
    }
    Start-Process -FilePath \$launchPath -WorkingDirectory \$dst
} catch {
    foreach (\$rel in \$added) {
        \$f = Join-Path \$dst \$rel
        if (Test-Path -LiteralPath \$f -PathType Leaf) { Remove-Item -LiteralPath \$f -Force -ErrorAction SilentlyContinue }
    }
    foreach (\$rel in \$backedUp) {
        \$bak = Join-Path \$rollback \$rel
        \$target = Join-Path \$dst \$rel
        if (Test-Path -LiteralPath \$bak) { Copy-Item -LiteralPath \$bak -Destination \$target -Force -ErrorAction SilentlyContinue }
    }
    throw
}

''';
    // Windows PowerShell 5 needs the UTF-8 BOM for localized paths.
    await scriptFile.writeAsString('\uFEFF$content', flush: true);
    return scriptFile;
  }

  /// Android 安全安装交接：
  /// 1. 再次验证包体大小与 SHA-256
  /// 2. 调用原生侧核对包名、递增 versionCode 及签名证书一致性，签名不符直接拒绝并删包
  /// 3. 校验通过后才优雅断开 VPN 并通过 FileProvider 调起系统安装确认
  Future<UpdateInstallResult> installAndroidApk({
    required File apkFile,
    required UpdateArtifact artifact,
    required PendingUpgradeSnapshot snapshot,
    required bool userConfirmedDisconnectAndInstall,
  }) async {
    if (!userConfirmedDisconnectAndInstall) {
      return const UpdateInstallResult(
        launched: false,
        cancelled: true,
        code: 'USER_CANCELLED',
        message: '已取消安装，当前连接与旧版客户端保持不变',
      );
    }

    await UpdateSecurity.verifyFileIntegrity(
      file: apkFile,
      expectedSize: artifact.size,
      expectedSha256: artifact.sha256,
    );

    final bridge = androidBridge;
    if (bridge == null) {
      return const UpdateInstallResult(
        launched: false,
        code: 'ANDROID_BRIDGE_UNAVAILABLE',
        message: '当前平台不支持 Android APK 安装桥接',
      );
    }

    Future<UpdateInstallResult> verify({required bool checkOnly}) async {
      final nativeRes = await bridge.verifyAndInstallApk(
        apkPath: apkFile.path,
        checkOnly: checkOnly,
        targetBuildNumber: snapshot.targetBuildNumber,
        expectedCertSha256: artifact.signingCertSha256,
      );

      if (!nativeRes.accepted) {
        // 临时权限/安装器错误可原地重试，其余失败删除不可信文件。
        final retryable = nativeRes.code == 'INSTALL_PERMISSION_REQUIRED' ||
            nativeRes.code == 'VPN_ACTIVE' ||
            nativeRes.code == 'INSTALL_INTENT_FAILED';
        if (!retryable && await apkFile.exists()) await apkFile.delete();
        return UpdateInstallResult(
          launched: false,
          cancelled: retryable,
          code: nativeRes.code,
          message: nativeRes.message,
        );
      }

      return UpdateInstallResult(
        launched: true,
        code: nativeRes.code,
        message: nativeRes.message,
      );
    }

    final checked = await verify(checkOnly: true);
    if (!checked.launched) return checked;
    return _handoff(snapshot, () => verify(checkOnly: false),
        exitAfterLaunch: false);
  }

  static Future<bool> _defaultLaunchWindowsInstaller(File installerFile) async {
    if (!Platform.isWindows ||
        p.extension(installerFile.path).toLowerCase() != '.exe') {
      return false;
    }
    // Windows ShellExecute prompts for UAC if the signed installer requires it.
    return launchUrl(installerFile.absolute.uri,
        mode: LaunchMode.externalApplication);
  }

  static Future<bool> _defaultLaunchPortableScript(File scriptFile) async {
    if (!Platform.isWindows) return false;
    final root = Platform.environment['SystemRoot'];
    if (root == null || !p.isAbsolute(root)) return false;
    final ready = File(p.join(scriptFile.parent.path, 'ready'));
    final confirmed = File(p.join(scriptFile.parent.path, 'confirmed'));
    if (await ready.exists() || await confirmed.exists()) return false;
    await Process.start(
      p.join(root, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
      ],
      mode: ProcessStartMode.detached,
      runInShell: false,
    );
    for (var i = 0; i < 60; i++) {
      if (await ready.exists()) {
        await confirmed.writeAsString('confirmed', flush: true);
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }
}

/// 升级后复核器：保留登录、订阅、模式，并对独享 S5 固定出口执行强制复核（失败严禁自动回退普通节点）
class PostUpgradeVerifier {
  static Future<void> savePendingSnapshot(
      PendingUpgradeSnapshot snapshot) async {
    final raw = json.encode(snapshot.toJson());
    if (PendingUpgradeSnapshot.tryParse(raw) == null) {
      throw const FormatException('升级前状态不完整');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(PendingUpgradeSnapshot.storageKey, raw)) {
      throw StateError('升级前状态保存失败');
    }
  }

  static Future<PendingUpgradeSnapshot?> loadPendingSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(PendingUpgradeSnapshot.storageKey);
    if (raw == null) return null;
    return PendingUpgradeSnapshot.tryParse(raw) ??
        (throw const FormatException('升级前状态损坏，请重新核对订阅和出口'));
  }

  static Future<void> clearPendingSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(PendingUpgradeSnapshot.storageKey) &&
        !await prefs.remove(PendingUpgradeSnapshot.storageKey)) {
      throw StateError('升级前状态清理失败');
    }
  }

  static PostUpgradeReviewResult evaluate({
    required PendingUpgradeSnapshot snapshot,
    required String? currentAccountEmail,
    required String? currentSubscriptionUrl,
    required String? currentProxyMode,
    required bool hasActiveS5Order,
    required String? activeS5OrderId,
    required String? activeS5ExpectedExitIp,
    required Object? s5GuardPayload,
    S5Guard? parsedGuard,
    required List<Group> currentGroups,
    required DateTime now,
  }) {
    // 1. 核对账号与订阅保留情况
    if (!snapshot.matchesAccount(currentAccountEmail)) {
      return PostUpgradeReviewResult(
        status: PostUpgradeStatus.stateIncomplete,
        message: '升级后登录账号状态不一致，请重新核对账号与订阅',
        mustBlockAutoFallbackToNormalNodes: snapshot.hadDedicatedS5,
      );
    }

    if (!snapshot.matchesSubscription(currentSubscriptionUrl)) {
      return PostUpgradeReviewResult(
        status: PostUpgradeStatus.stateIncomplete,
        message: '升级后订阅地址未完整保留，请先刷新并核对订阅',
        mustBlockAutoFallbackToNormalNodes: snapshot.hadDedicatedS5,
      );
    }

    if (snapshot.proxyMode != null && snapshot.proxyMode != currentProxyMode) {
      return PostUpgradeReviewResult(
        status: PostUpgradeStatus.stateIncomplete,
        message: '升级后代理模式发生变化，请先核对代理模式',
        mustBlockAutoFallbackToNormalNodes: snapshot.hadDedicatedS5,
      );
    }

    // 2. 若升级前启用了 S5 独享订单固定出口，执行严格复核；失败时明确阻断，严禁自动切普通节点
    if (snapshot.hadDedicatedS5) {
      if (!hasActiveS5Order || activeS5OrderId != snapshot.s5OrderId) {
        return const PostUpgradeReviewResult(
          status: PostUpgradeStatus.s5VerificationFailed,
          message: '升级后未找到原独享 S5 有效订单，已暂停自动连接，严禁自动改走普通节点',
          mustBlockAutoFallbackToNormalNodes: true,
        );
      }

      if (activeS5ExpectedExitIp != snapshot.s5ExpectedExitIp) {
        return const PostUpgradeReviewResult(
          status: PostUpgradeStatus.s5VerificationFailed,
          message: '升级后独享订单登记的固定出口 IP 与升级前不一致，已阻断连接，严禁自动切普通节点',
          mustBlockAutoFallbackToNormalNodes: true,
        );
      }

      final guard = parsedGuard ??
          S5Guard.parse(s5GuardPayload, snapshot.s5ExpectedExitIp!);
      final matchedGroup = guard.match(currentGroups, now);
      if (matchedGroup == null ||
          (snapshot.s5GroupName != null &&
              snapshot.s5GroupName != matchedGroup.name)) {
        return const PostUpgradeReviewResult(
          status: PostUpgradeStatus.s5VerificationFailed,
          message: '升级后独享 S5 出口校验未通过或订阅分组不匹配，请刷新订单与订阅后再连接（禁止自动切普通节点）',
          mustBlockAutoFallbackToNormalNodes: true,
        );
      }

      return PostUpgradeReviewResult(
        status: PostUpgradeStatus.verified,
        message: '升级完成，原登录态、订阅及独享 S5 固定出口分组（${matchedGroup.name}）已复核通过',
        mustBlockAutoFallbackToNormalNodes: false,
        matchedS5GroupName: matchedGroup.name,
      );
    }

    return PostUpgradeReviewResult(
      status: PostUpgradeStatus.verified,
      message: '升级完成，登录态、订阅与模式（${currentProxyMode ?? "默认"}）已保留',
      mustBlockAutoFallbackToNormalNodes: false,
    );
  }
}

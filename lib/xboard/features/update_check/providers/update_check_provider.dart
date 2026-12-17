import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/update_check_state.dart';
import '../models/update_models.dart';
import '../services/update_downloader.dart';
import '../services/update_installer.dart';
import '../services/update_security.dart';
import '../services/update_service.dart';

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());
final updateDownloaderProvider =
    Provider<UpdateDownloader>((ref) => UpdateDownloader());

final updateCheckProvider =
    StateNotifierProvider<UpdateCheckNotifier, UpdateCheckState>((ref) {
  final updateService = ref.watch(updateServiceProvider);
  final downloader = ref.watch(updateDownloaderProvider);
  return UpdateCheckNotifier(
    updateService: updateService,
    downloader: downloader,
  );
});

class UpdateCheckNotifier extends StateNotifier<UpdateCheckState> {
  final UpdateService _updateService;
  final UpdateDownloader _downloader;
  final Future<Directory> Function()? _updatesDirProvider;
  CancelToken? _activeCancelToken;

  bool get _busy =>
      state.isChecking ||
      _activeCancelToken != null ||
      state.downloadPhase == UpdateDownloadPhase.installing;

  UpdateCheckNotifier({
    required UpdateService updateService,
    UpdateDownloader? downloader,
    Future<Directory> Function()? updatesDirProvider,
  })  : _updateService = updateService,
        _downloader = downloader ?? UpdateDownloader(),
        _updatesDirProvider = updatesDirProvider,
        super(const UpdateCheckState());

  Future<void> initialize() async {
    XBoardLogger.info('开始检查更新');
    await checkForUpdates();
  }

  Future<void> refresh() async {
    XBoardLogger.info('刷新检查更新');
    await checkForUpdates();
  }

  /// 检查更新（支持多源降级，开始或失败时强制清理上次的下载地址，绝不复用旧结果）
  Future<void> checkForUpdates() async {
    if (!mounted || _busy) return;
    state = state.copyWith(
      isChecking: true,
      error: null,
      clearUpdateInfo: true,
      clearDownloadInfo: true,
    );

    try {
      final identity = await _updateService.getRuntimeIdentity();
      if (!mounted) return;
      state = state.copyWith(
        currentVersion: identity.versionName,
        currentBuildNumber: identity.buildNumber,
        error: null,
      );

      final result = await _updateService.checkForUpdatesWithFallback();
      if (!mounted) return;

      state = state.copyWith(
        isChecking: false,
        hasUpdate: result.hasUpdate,
        currentVersion: result.currentVersion,
        currentBuildNumber: result.currentBuildNumber,
        latestVersion: result.latestVersion,
        latestBuildNumber: result.latestBuildNumber,
        updateUrl: result.hasUpdate ? result.updateUrl : null,
        releaseNotes: result.releaseNotes,
        forceUpdate: result.hasUpdate ? result.forceUpdate : false,
        isLegacyGuidance: result.isLegacyGuidance,
        channel: result.channel,
        artifact: result.hasUpdate ? result.artifact : null,
        sourceUrl: result.sourceUrl,
        error: null,
      );
    } catch (e) {
      if (!mounted) return;
      XBoardLogger.error('检查更新失败', e.runtimeType);
      // 失败时明确清空上一次的 hasUpdate/updateUrl/artifact，防止复用旧下载地址
      state = state.copyWith(
        isChecking: false,
        error: e is UpdateSecurityException ? e.code : e.runtimeType.toString(),
        clearUpdateInfo: true,
        clearDownloadInfo: true,
      );
    }
  }

  /// 在应用内下载并校验已验签的更新包（支持连接期间后台下载，不中断当前连接）
  Future<File?> downloadVerifiedUpdate() async {
    if (!mounted || _busy) return null;
    final artifact = state.artifact;
    if (artifact == null || state.isLegacyGuidance) {
      state = state.copyWith(
        downloadPhase: UpdateDownloadPhase.error,
        statusMessage: '当前更新不包含可校验的签名安装包',
      );
      return null;
    }

    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;

    state = state.copyWith(
      downloadPhase: UpdateDownloadPhase.downloading,
      downloadProgress: 0,
      downloadedBytes: 0,
      totalBytes: artifact.size,
      downloadedFilePath: null,
      statusMessage: '正在下载更新包（保持当前网络连接不断开）...',
      error: null,
    );

    try {
      final updatesDir = await _resolveUpdatesDirectory();
      final verifiedFile = await _downloader.downloadAndVerify(
        artifact: artifact,
        updatesDir: updatesDir,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted || cancelToken.isCancelled) return;
          final ratio = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          state = state.copyWith(
            downloadPhase: UpdateDownloadPhase.downloading,
            downloadProgress: ratio,
            downloadedBytes: received,
            totalBytes: total,
            statusMessage: '正在下载 ${(ratio * 100).toStringAsFixed(0)}%',
            error: null,
          );
        },
        onVerifying: () {
          if (!mounted) return;
          state = state.copyWith(
            downloadPhase: UpdateDownloadPhase.verifying,
            downloadProgress: 1.0,
            statusMessage: '正在校验包体大小与 SHA-256 完整性...',
            error: null,
          );
        },
      );

      if (!mounted) return verifiedFile;
      _activeCancelToken = null;
      state = state.copyWith(
        downloadPhase: UpdateDownloadPhase.readyToInstall,
        downloadProgress: 1.0,
        downloadedBytes: artifact.size,
        totalBytes: artifact.size,
        downloadedFilePath: verifiedFile.path,
        statusMessage: '下载并校验通过，请确认安全断开代理后开始安装',
        error: null,
      );
      return verifiedFile;
    } on UpdateDownloadCancelledException {
      if (!mounted) return null;
      _activeCancelToken = null;
      state = state.copyWith(
        downloadPhase: UpdateDownloadPhase.cancelled,
        downloadProgress: 0,
        downloadedBytes: 0,
        downloadedFilePath: null,
        statusMessage: '下载已取消，您可继续使用当前版本或随时重试',
        error: null,
      );
      return null;
    } catch (e) {
      if (!mounted) return null;
      _activeCancelToken = null;
      state = state.copyWith(
        downloadPhase: UpdateDownloadPhase.error,
        downloadProgress: 0,
        downloadedBytes: 0,
        downloadedFilePath: null,
        statusMessage: e is UpdateSecurityException
            ? '更新包校验失败（${e.code}），请重试'
            : '无法完成下载，请检查网络和可用空间后重试',
        error: null,
      );
      return null;
    }
  }

  /// 取消正在进行的下载
  void cancelDownload() {
    final token = _activeCancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  /// 在用户同意后执行安全安装交接
  Future<UpdateInstallResult> performSafeInstall({
    required UpdateInstaller installer,
    required PendingUpgradeSnapshot snapshot,
    required bool userConfirmedDisconnectAndInstall,
    Directory? portableAppRootDir,
    Directory? portableStagingDir,
    Directory? portableRollbackDir,
  }) async {
    if (!mounted || _busy) {
      return const UpdateInstallResult(
        launched: false,
        code: 'UPDATE_BUSY',
        message: '已有更新操作正在进行，请稍后再试',
      );
    }
    final artifact = state.artifact;
    final filePath = state.downloadedFilePath;
    if (artifact == null || filePath == null || filePath.isEmpty) {
      return const UpdateInstallResult(
        launched: false,
        code: 'NO_VERIFIED_FILE',
        message: '请先下载并校验更新包',
      );
    }

    if (!userConfirmedDisconnectAndInstall) {
      return const UpdateInstallResult(
        launched: false,
        cancelled: true,
        code: 'USER_CANCELLED',
        message: '已取消安装，当前连接与旧版保持不变',
      );
    }

    state = state.copyWith(
      downloadPhase: UpdateDownloadPhase.installing,
      statusMessage: '正在保存配置并安全断开代理...',
      error: null,
    );

    final file = File(filePath);
    UpdateInstallResult result;
    try {
      switch (artifact.installType) {
        case UpdateInstallType.windowsInstaller:
          result = await installer.installWindowsInstaller(
            installerFile: file,
            artifact: artifact,
            snapshot: snapshot,
            userConfirmedDisconnectAndInstall: true,
          );
          break;
        case UpdateInstallType.windowsPortable:
          final rootDir =
              portableAppRootDir ?? File(Platform.resolvedExecutable).parent;
          final updatesDir = await _resolveUpdatesDirectory();
          final session = await updatesDir.createTemp('portable-');
          result = await installer.installWindowsPortable(
            zipFile: file,
            artifact: artifact,
            appRootDir: rootDir,
            stagingDir: portableStagingDir ??
                Directory(p.join(session.path, 'staging')),
            rollbackDir: portableRollbackDir ??
                Directory(p.join(session.path, 'rollback')),
            executableName: portableAppRootDir == null
                ? p.basename(Platform.resolvedExecutable)
                : 'Flclash.exe',
            snapshot: snapshot,
            userConfirmedDisconnectAndInstall: true,
          );
          break;
        case UpdateInstallType.androidApk:
          result = await installer.installAndroidApk(
            apkFile: file,
            artifact: artifact,
            snapshot: snapshot,
            userConfirmedDisconnectAndInstall: true,
          );
          break;
        default:
          result = const UpdateInstallResult(
            launched: false,
            code: 'UNSUPPORTED_INSTALL_TYPE',
            message: '当前安装方式暂不支持应用内直装，请前往可信下载页手动安装',
          );
      }
    } catch (_) {
      result = const UpdateInstallResult(
        launched: false,
        code: 'INSTALL_EXCEPTION',
        message: '安装交接失败，请核对连接状态及更新文件后重试',
      );
    }

    if (!mounted) return result;
    if (!result.launched) {
      state = state.copyWith(
        downloadPhase: result.cancelled
            ? UpdateDownloadPhase.readyToInstall
            : UpdateDownloadPhase.error,
        statusMessage: result.message,
        error: null,
      );
    } else {
      // Android's installer is a separate activity. The user can cancel there.
      final android = artifact.installType == UpdateInstallType.androidApk;
      state = state.copyWith(
        downloadPhase: android
            ? UpdateDownloadPhase.readyToInstall
            : UpdateDownloadPhase.installing,
        statusMessage: result.message,
        error: null,
      );
    }
    return result;
  }

  Future<Directory> _resolveUpdatesDirectory() async {
    if (_updatesDirProvider != null) {
      return await _updatesDirProvider!();
    }
    final base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'updates'));
  }

  @override
  void dispose() {
    cancelDownload();
    super.dispose();
  }
}

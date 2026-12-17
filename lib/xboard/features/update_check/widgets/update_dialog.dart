import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/update_check_state.dart';
import '../models/update_models.dart';
import '../providers/update_check_provider.dart';
import '../services/runtime_update_bridge.dart';
import '../services/update_installer.dart';
import '../services/update_security.dart';
import '../services/upgrade_review.dart';
import '../services/upgrade_runtime.dart';

class UpdateDialog extends ConsumerWidget {
  final UpdateCheckState state;
  final UpdateInstaller? installerOverride;
  final bool? isConnectedOverride;

  const UpdateDialog({
    super.key,
    required this.state,
    this.installerOverride,
    this.isConnectedOverride,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveState = ref.watch(updateCheckProvider);
    final effective = liveState.hasUpdate ||
            liveState.downloadPhase != UpdateDownloadPhase.idle
        ? liveState
        : state;
    final notifier = ref.read(updateCheckProvider.notifier);
    final isConnected = isConnectedOverride ?? globalState.isStart;

    final isDownloading =
        effective.downloadPhase == UpdateDownloadPhase.downloading;
    final isVerifying =
        effective.downloadPhase == UpdateDownloadPhase.verifying;
    final isReady =
        effective.downloadPhase == UpdateDownloadPhase.readyToInstall;
    final isInstalling =
        effective.downloadPhase == UpdateDownloadPhase.installing;
    final isBusy = isDownloading || isVerifying || isInstalling;

    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Row(
        children: [
          Icon(
            effective.forceUpdate ? Icons.warning : Icons.system_update,
            color: effective.forceUpdate
                ? Colors.red
                : Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              effective.forceUpdate
                  ? appLocalizations
                      .updateCheckForceUpdate(effective.latestVersion ?? '')
                  : appLocalizations.updateCheckNewVersionFound(
                      effective.latestVersion ?? ''),
              style: TextStyle(
                color: effective.forceUpdate ? Colors.red : null,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primaryContainer
                    .withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 16,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${appLocalizations.updateCheckCurrentVersion(effective.currentVersion ?? '')}'
                          '${effective.currentBuildNumber != null ? " (${effective.currentBuildNumber})" : ""}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  if (effective.artifact != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '通道：${effective.artifact!.channel.value} · '
                      '包类型：${effective.artifact!.installType.value} · '
                      '大小：${_formatBytes(effective.artifact!.size)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.72),
                          ),
                    ),
                  ] else if (effective.isLegacyGuidance) ...[
                    const SizedBox(height: 6),
                    Text(
                      '旧协议引导升级：将打开可信下载页选择适配版本',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withValues(alpha: 0.72),
                          ),
                    ),
                  ],
                ],
              ),
            ),
            if (isConnected && effective.artifact != null) ...[
              const SizedBox(height: 10),
              Text(
                '当前代理连接中：下载期间保持不断线；校验通过后经您同意再安全断开代理并安装。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
              ),
            ],
            if (effective.releaseNotes != null &&
                effective.releaseNotes!.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                appLocalizations.updateCheckReleaseNotes,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 120),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .outline
                        .withValues(alpha: 0.2),
                  ),
                ),
                padding: const EdgeInsets.all(12),
                child: SingleChildScrollView(
                  child: Text(
                    effective.releaseNotes!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          height: 1.4,
                        ),
                  ),
                ),
              ),
            ],
            if (isDownloading || isVerifying || isInstalling) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: isDownloading ? effective.downloadProgress : null,
              ),
              const SizedBox(height: 6),
              Text(
                effective.statusMessage ??
                    (isDownloading
                        ? '已下载 ${_formatBytes(effective.downloadedBytes)} / ${_formatBytes(effective.totalBytes)}'
                        : '处理中...'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else if (effective.statusMessage != null &&
                effective.statusMessage!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                effective.statusMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color:
                          effective.downloadPhase == UpdateDownloadPhase.error
                              ? Colors.red
                              : (isReady ? Colors.green.shade700 : null),
                    ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (isDownloading)
          TextButton(
            onPressed: () => notifier.cancelDownload(),
            child: const Text('取消下载'),
          )
        else if (!effective.forceUpdate && !isInstalling)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(appLocalizations.updateCheckUpdateLater),
          ),
        if (effective.isLegacyGuidance || effective.artifact == null)
          ElevatedButton.icon(
            onPressed: isBusy
                ? null
                : () async {
                    if (effective.updateUrl != null &&
                        effective.updateUrl!.isNotEmpty) {
                      await _launchTrustedUrl(effective.updateUrl!);
                    }
                    if (context.mounted && !effective.forceUpdate) {
                      Navigator.of(context).pop();
                    }
                  },
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(
              effective.forceUpdate
                  ? appLocalizations.updateCheckMustUpdate
                  : '前往可信下载页',
            ),
          )
        else if (isReady)
          ElevatedButton.icon(
            onPressed: () => _confirmAndInstall(context, ref, effective),
            icon: const Icon(Icons.install_desktop, size: 18),
            label: Text(isConnected ? '安全断开并安装' : '立即安装'),
            style: effective.forceUpdate
                ? ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  )
                : null,
          )
        else
          ElevatedButton.icon(
            onPressed: isBusy ? null : () => notifier.downloadVerifiedUpdate(),
            icon: const Icon(Icons.download, size: 18),
            label: Text(
              effective.downloadPhase == UpdateDownloadPhase.error ||
                      effective.downloadPhase == UpdateDownloadPhase.cancelled
                  ? '重试下载'
                  : (effective.forceUpdate
                      ? appLocalizations.updateCheckMustUpdate
                      : appLocalizations.updateCheckUpdateNow),
            ),
            style: effective.forceUpdate
                ? ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  )
                : null,
          ),
      ],
    );
  }

  Future<void> _confirmAndInstall(
    BuildContext context,
    WidgetRef ref,
    UpdateCheckState effective,
  ) async {
    final notifier = ref.read(updateCheckProvider.notifier);
    void inform(String message) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }

    if (upgradeGate.blocked) {
      inform('已有升级任务或出口复核尚未完成。');
      return;
    }
    upgradeGate.handingOff = true;
    try {
      final snapshot = await runtimeUpgradeReview(ref).capture(
        fromVersion: effective.currentVersion ?? '',
        fromBuild: effective.currentBuildNumber ?? 0,
        targetVersion: effective.latestVersion ?? '',
        targetBuild: effective.latestBuildNumber ?? 0,
      );
      if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final current = ref.read(updateCheckProvider);
      if (current.artifact != effective.artifact ||
          current.downloadPhase != UpdateDownloadPhase.readyToInstall) {
        return;
      }
      final installer = installerOverride ??
          UpdateInstaller(
            proxyLifecycle: RuntimeUpdateProxyLifecycle(),
            androidBridge: RuntimeAndroidApkInstallBridge(),
          );
      await notifier.performSafeInstall(
        installer: installer,
        snapshot: snapshot,
        userConfirmedDisconnectAndInstall: true,
      );
    } on ReviewFailure catch (error) {
      inform(error.message);
    } catch (_) {
      inform('未能确认升级前的线路和订单状态，请刷新后重试。');
    } finally {
      upgradeGate.handingOff = false;
    }
  }

  Future<void> _launchTrustedUrl(String url) async {
    try {
      final uri = UpdateSecurity.validateDownloadUri(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      // 拒绝非法或非 HTTPS 链接
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

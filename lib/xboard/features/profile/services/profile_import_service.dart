import 'package:fl_clash/common/private_profile.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/features/profile/profile.dart';
import 'package:fl_clash/xboard/features/subscription/services/encrypted_subscription_service.dart';
import 'package:fl_clash/xboard/features/subscription/utils/utils.dart';
import 'package:fl_clash/xboard/core/core.dart';
import 'package:fl_clash/xboard/config/utils/config_file_loader.dart';
final xboardProfileImportServiceProvider = Provider<XBoardProfileImportService>((ref) {
  return XBoardProfileImportService(ref);
});
class XBoardProfileImportService {
  final Ref _ref;
  bool _isImporting = false;
  static const int maxRetries = 3;
  static const Duration retryDelay = Duration(seconds: 2);
  static const Duration downloadTimeout = Duration(seconds: 30);
  XBoardProfileImportService(this._ref);
  Future<ImportResult> importSubscription(
    String url, {
    bool Function()? canCommit,
    Function(ImportStatus, double, String?)? onProgress,
  }) async {
    if (_isImporting) {
      return ImportResult.failure(
        errorMessage: '正在导入中，请稍候',
        errorType: ImportErrorType.unknownError,
      );
    }
    _isImporting = true;
    final stopwatch = Stopwatch()..start();
    try {
      if (url.trim().isEmpty) throw const FormatException('订阅链接为空');
      onProgress?.call(ImportStatus.downloading, 0.2, '下载配置文件');
      // 通过核心校验前不修改现有配置、节点选择或连接状态。
      final initialId = _ref.read(currentProfileIdProvider);
      final downloaded = await _downloadAndValidateProfile(url);
      onProgress?.call(ImportStatus.adding, 0.9, '更新订阅配置');
      final profile = await _install(downloaded, initialId, canCommit);
      stopwatch.stop();
      onProgress?.call(ImportStatus.success, 1.0, '导入成功');
      ProfileLogger.info('订阅配置导入成功，耗时: ${stopwatch.elapsedMilliseconds}ms');
      return ImportResult.success(
        profile: profile,
        duration: stopwatch.elapsed,
      );
    } catch (e) {
      stopwatch.stop();
      ProfileLogger.error('订阅配置导入失败：${e.runtimeType}');
      final errorType = _classifyError(e);
      final userMessage = _getUserFriendlyErrorMessage(e, errorType);
      onProgress?.call(ImportStatus.failed, 0.0, userMessage);
      return ImportResult.failure(
        errorMessage: userMessage,
        errorType: errorType,
        duration: stopwatch.elapsed,
      );
    } finally {
      _isImporting = false;
    }
  }
  Future<ImportResult> importSubscriptionWithRetry(
    String url, {
    Function(ImportStatus, double, String?)? onProgress,
    int retries = maxRetries,
  }) async {
    for (int attempt = 1; attempt <= retries; attempt++) {
      ProfileLogger.debug('导入尝试 $attempt/$retries');
      final result = await importSubscription(url, onProgress: onProgress);
      if (result.isSuccess) {
        return result;
      }
      if (result.errorType != ImportErrorType.networkError &&
          result.errorType != ImportErrorType.downloadError) {
        return result;
      }
      if (attempt == retries) {
        return result;
      }
      ProfileLogger.debug('等待 ${retryDelay.inSeconds} 秒后重试');
      onProgress?.call(ImportStatus.downloading, 0.0, '第 $attempt 次尝试失败，等待重试...');
      await Future.delayed(retryDelay);
    }
    return ImportResult.failure(
      errorMessage: '多次重试后仍然失败',
      errorType: ImportErrorType.networkError,
    );
  }
  Future<Profile> _downloadAndValidateProfile(String url) async {
    final preferEncrypt = await ConfigFileLoaderHelper.getPreferEncrypt();
    if (!(privateProfileEnabled && profileCredential(url)!=null) && preferEncrypt && SubscriptionUrlHelper.shouldUseEncryptedService(url)) {
      return _downloadEncryptedProfile(url);
    }
    final staged = Profile.normal(url: url);
    final download = staged.update();
    try {
      return await download.timeout(downloadTimeout);
    } on TimeoutException {
      // Future.timeout 不会中断底层写入，过期的下载完成后清理其临时文件。
      unawaited(download.then<void>((_) async {
        try {
          await File(await appPath.getProfilePath(staged.id)).delete();
        } on FileSystemException {
          ProfileLogger.warning('无法清理过期的下载文件');
        }
      }, onError: (Object _) {}));
      rethrow;
    }
  }

  /// 下载加密的订阅配置
  Future<Profile> _downloadEncryptedProfile(String url) async {
    Future<SubscriptionResult> fetch(String? token) =>
        EncryptedSubscriptionService.getSubscriptionSmart(
          token,
          preferEncrypt: true,
          enableRace: true,
        );

    SubscriptionResult? result;
    try {
      result = await fetch(null);
    } catch (_) {
      ProfileLogger.warning('登录会话获取订阅失败，尝试订阅链接');
    }
    if (result == null || !result.success) {
      final token = SubscriptionUrlHelper.extractTokenFromUrl(url);
      if (token == null) throw const FormatException('订阅链接格式错误');
      result = await fetch(token);
    }
    final content = result.content;
    if (!result.success || content == null || content.trim().isEmpty) {
      throw const FormatException('加密配置下载失败');
    }
    final info = await ProfileSubscriptionInfoService.instance.getSubscriptionInfo(
      subscriptionUserInfo: result.subscriptionUserInfo,
    );
    return Profile.normal(url: url).copyWith(subscriptionInfo: info).saveFileWithString(content);
  }

  Future<Profile> _install(
    Profile downloaded,
    String? initialId,
    bool Function()? canCommit,
  ) async {
    final staged = File(await appPath.getProfilePath(downloaded.id));
    final profiles = _ref.read(profilesProvider);
    final selected = profiles.getProfile(_ref.read(currentProfileIdProvider));
    final existing = selected?.url == downloaded.url
        ? selected
        : profiles.where((p) => p.url == downloaded.url).firstOrNull;
    bool committed = false;
    try {
      final target = existing == null ? null : await appPath.getProfilePath(existing.id);
      if (canCommit?.call() == false) throw StateError('导入已取消');
      final notifier = _ref.read(profilesProvider.notifier);
      if (existing == null) {
        // 全新订阅校验通过后才切换，保留其他配置。
        notifier.setProfile(downloaded);
        committed = true;
        if (_ref.read(currentProfileIdProvider) == initialId) {
          _ref.read(currentProfileIdProvider.notifier).value = downloaded.id;
        }
        return downloaded;
      }

      // 最后一次异步操作之后再取最新状态，保留下载期间的节点与分组选择。
      final latest = _ref.read(profilesProvider).getProfile(existing.id);
      if (latest == null || latest.url != downloaded.url) {
        throw StateError('订阅已被移除或更改');
      }
      final merged = latest.copyWith(
        lastUpdateDate: downloaded.lastUpdateDate,
        subscriptionInfo: downloaded.subscriptionInfo,
      );
      // 文件位于同一目录。替换和更新状态之间不让出执行权，不清空当前 ID。
      staged.renameSync(target!);
      committed = true;
      notifier.setProfile(merged);
      final currentId = _ref.read(currentProfileIdProvider);
      if (currentId == merged.id) {
        globalState.appController.applyProfileDebounce(silence: true);
      } else if (currentId == initialId) {
        // 切回已有的账号订阅；如果用户在下载过程中手动更换了配置，则尊重其选择。
        _ref.read(currentProfileIdProvider.notifier).value = merged.id;
      }
      return merged;
    } finally {
      if (!committed && existing?.id != downloaded.id) {
        try {
          await staged.delete();
        } on FileSystemException {
          ProfileLogger.warning('无法清理临时订阅文件');
        }
      }
    }
  }

  ImportErrorType _classifyError(dynamic error) {
    if (error is FileSystemException) return ImportErrorType.storageError;
    if (error is SocketException || error is TimeoutException) return ImportErrorType.networkError;
    final errorString = error.toString().toLowerCase();
    if (errorString.contains('timeout') ||
        errorString.contains('连接失败') ||
        errorString.contains('network')) {
      return ImportErrorType.networkError;
    }
    if (errorString.contains('下载') ||
        errorString.contains('http') ||
        errorString.contains('响应')) {
      return ImportErrorType.downloadError;
    }
    if (errorString.contains('validateconfig') ||
        errorString.contains('格式错误') ||
        errorString.contains('解析') ||
        errorString.contains('配置文件格式错误') ||
        errorString.contains('clash配置') ||
        errorString.contains('invalid config')) {
      return ImportErrorType.validationError;
    }
    if (errorString.contains('存储') ||
        errorString.contains('文件') ||
        errorString.contains('保存')) {
      return ImportErrorType.storageError;
    }
    return ImportErrorType.unknownError;
  }
  String _getUserFriendlyErrorMessage(dynamic error, ImportErrorType errorType) {
    if(error is ProfileUnavailable)return error.toString();
    final errorString = error.toString();

    switch (errorType) {
      case ImportErrorType.networkError:
        return '网络连接失败，请检查网络设置后重试';
      case ImportErrorType.downloadError:
        // 特殊处理User-Agent相关错误
        if (errorString.contains('Invalid HTTP header field value')) {
          return '配置文件下载失败：HTTP请求头格式错误，请稍后重试';
        }
        if (errorString.contains('FormatException')) {
          return '配置文件下载失败：请求格式错误，请稍后重试';
        }
        return '配置文件下载失败，请检查订阅链接是否正确';
      case ImportErrorType.validationError:
        return '配置文件格式验证失败，请联系服务提供商检查配置格式';
      case ImportErrorType.storageError:
        return '保存配置失败，请检查存储空间';
      case ImportErrorType.unknownError:
        // 简化未知错误的显示，避免显示技术细节
        if (errorString.contains('Invalid HTTP header field value') ||
            errorString.contains('FormatException')) {
          return '导入失败：应用配置错误，请稍后重试或重启应用';
        }
        return '导入失败，请稍后重试或联系技术支持';
    }
  }
  bool get isImporting => _isImporting;
}

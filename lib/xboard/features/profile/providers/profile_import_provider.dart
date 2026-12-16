import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/xboard/features/profile/profile.dart';
class ProfileImportNotifier extends StateNotifier<ImportState> {
  final Ref _ref;

  ProfileImportNotifier(this._ref) : super(const ImportState());

  Future<bool>? _pending;
  String? _pendingUrl;
  int _revision = 0;

  Future<bool> importSubscription(String url, {bool forceRefresh = false}) {
    final pending = _pending;
    if (pending != null && _pendingUrl == url) return pending;
    final last = state.lastSuccessTime;
    if (!forceRefresh && pending == null &&
        state.status == ImportStatus.success && state.currentUrl == url &&
        last != null && DateTime.now().difference(last) < const Duration(seconds: 30)) {
      return Future.value(true);
    }

    // 同一订阅的并发请求共享结果。链接变更时，旧下载不再允许写入。
    final revision = ++_revision;
    _pendingUrl = url;
    final operation = Future<bool>.microtask(() async {
      if (pending != null) await pending;
      if (!mounted || revision != _revision) return false;
      return _import(url, revision);
    });
    late final Future<bool> result;
    result = operation.whenComplete(() {
      if (identical(_pending, result)) {
        _pending = null;
        _pendingUrl = null;
      }
    });
    _pending = result;
    return result;
  }

  Future<bool> _import(String url, int revision) async {
    bool active() => mounted && revision == _revision;


    state = ImportState(
      status: ImportStatus.downloading,
      isImporting: true,
      progress: 0.0,
      message: '开始导入订阅',
      currentUrl: url,
    );

    try {
      // 使用实际的导入服务
      final importService = _ref.read(xboardProfileImportServiceProvider);

      final result = await importService.importSubscription(
        url,
        canCommit: active,
        onProgress: (status, progress, message) {
          if (!active()) return;
          state = state.copyWith(
            status: status,
            progress: progress,
            message: message,
          );
        },
      );

      if (!active()) return false;
      state = state.copyWith(
        status: result.isSuccess ? ImportStatus.success : ImportStatus.failed,
        isImporting: false,
        progress: result.isSuccess ? 1.0 : 0.0,
        message: result.isSuccess ? '导入成功' : result.errorMessage ?? '导入失败',
        lastSuccessTime: result.isSuccess ? DateTime.now() : null,
        lastResult: result,
      );

      return result.isSuccess;
    } catch (_) {
      if (!active()) return false;
      state = state.copyWith(
        status: ImportStatus.failed,
        isImporting: false,
        progress: 0.0,
        message: '订阅导入失败，请稍后重试',
      );
      return false;
    }
  }
  Future<bool> retryLastImport() async {
    final url = state.currentUrl;
    if (url == null || url.isEmpty) {
      commonPrint.log('ProfileImport: 没有可重试的导入URL');
      return false;
    }
    return importSubscription(url, forceRefresh: true);
  }
  void cancelImport() {
    _revision++;
    _pendingUrl = null;
    if (state.isImporting) {
      state = state.copyWith(
        status: ImportStatus.idle,
        isImporting: false,
        message: '导入已取消',
      );
    }
    commonPrint.log('ProfileImport: 请求取消导入操作');
  }
  void clearState() {
    cancelImport();
    state = const ImportState();
    commonPrint.log('ProfileImport: 请求清除导入状态');
  }
  void clearError() {
    if (state.lastResult?.isSuccess == false) {
      state = state.copyWith(
        status: ImportStatus.idle,
        message: null,
        lastResult: null,
      );
    }
  }
  bool get hasError => state.lastResult?.isSuccess == false;
  String? get errorMessage => state.lastResult?.errorMessage;
  ImportErrorType? get errorType => state.lastResult?.errorType;
  bool get canRetry => hasError && state.currentUrl?.isNotEmpty == true;
}
final profileImportProvider = StateNotifierProvider<ProfileImportNotifier, ImportState>((ref) {
  return ProfileImportNotifier(ref);
});
extension ProfileImportProviderExtension on WidgetRef {
  ImportState get importState => watch(profileImportProvider);
  ProfileImportNotifier get importNotifier => read(profileImportProvider.notifier);
  bool get isImporting => watch(profileImportProvider.select((state) => state.isImporting));
  double get importProgress => watch(profileImportProvider.select((state) => state.progress));
  String get importStatusText => watch(profileImportProvider.select((state) => state.statusText));
  bool get hasImportError => watch(profileImportProvider.select((state) => state.lastResult?.isSuccess == false));
}

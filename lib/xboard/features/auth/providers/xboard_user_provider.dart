import 'package:fl_clash/xboard/core/core.dart';
import '../../sessions/pair_api.dart';
import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/controller.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:fl_clash/xboard/features/auth/auth.dart';
import 'package:fl_clash/xboard/services/services.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:fl_clash/xboard/features/profile/providers/profile_import_provider.dart';
final userInfoProvider = StateProvider<UserInfoData?>((ref) => null);
final subscriptionInfoProvider = StateProvider<SubscriptionData?>((ref) => null);
final userUIStateProvider = StateProvider<UIState>((ref) => const UIState());
class XBoardUserAuthNotifier extends Notifier<UserAuthState> {
  late final XBoardStorageService _storageService;
  int _session = 0;

  @override
  UserAuthState build() {
    _storageService = ref.read(storageServiceProvider);
    return const UserAuthState();
  }
  Future<bool> quickAuth() async {
    try {
      commonPrint.log('快速认证检查：检查域名服务登录状态...');
      final hasToken = await XBoardSDK.isLoggedIn()
          .timeout(const Duration(seconds: 5), onTimeout: () {
        commonPrint.log('快速认证超时，假设无token');
        return false;
      });

      if (hasToken) {
        String? email;
        UserInfoData? userInfo;
        SubscriptionData? subscriptionInfo;
        try {
          final emailResult = await _storageService.getUserEmail()
              .timeout(const Duration(seconds: 2));
          email = emailResult.dataOrNull;

          final userInfoResult = await _storageService.getUserInfo()
              .timeout(const Duration(seconds: 2));
          userInfo = userInfoResult.dataOrNull;

          final subscriptionInfoResult = await _storageService.getSubscriptionInfo()
              .timeout(const Duration(seconds: 2));
          subscriptionInfo = subscriptionInfoResult.dataOrNull;
        } catch (e) {
          commonPrint.log('获取缓存数据失败，但继续进行认证：${e.runtimeType}');
        }

        state = state.copyWith(
          isAuthenticated: true,
          isInitialized: true,
          email: email,
          userInfo: userInfo,
          subscriptionInfo: subscriptionInfo,
        );

        if (userInfo != null) {
          ref.read(userInfoProvider.notifier).state = userInfo;
        }
        if (subscriptionInfo != null) {
          ref.read(subscriptionInfoProvider.notifier).state = subscriptionInfo;
        }

        commonPrint.log('快速认证成功：已有token，直接进入主界面. isInitialized: ${state.isInitialized}');
        _backgroundTokenValidation();

        // 首页状态检查负责一次性刷新订阅，并在有效时导入。
        return true;
      } else {
        commonPrint.log('快速认证：无本地token，显示登录页面. isInitialized: ${state.isInitialized}');
        state = state.copyWith(isInitialized: true);
        return false;
      }
    } catch (e) {
      commonPrint.log('快速认证失败：${e.runtimeType}');
      state = state.copyWith(isInitialized: true);
      return false;
    } finally {
      if (!state.isInitialized) {
        commonPrint.log('强制设置初始化状态为true. isInitialized: ${state.isInitialized}');
        state = state.copyWith(isInitialized: true);
      }
    }
  }
  void _backgroundTokenValidation() {
    Future.delayed(const Duration(milliseconds: 1000), () async {
      try {
        commonPrint.log('后台验证token有效性...');
        final isValid = await XBoardSDK.isLoggedIn();
        if (!state.isAuthenticated) return;
        if (!isValid) {
          commonPrint.log('Token验证失败，显示登录过期提示');
          _showTokenExpiredDialog();
        }
      } catch (e) {
        commonPrint.log('后台token验证异常：${e.runtimeType}');
      }
    });
  }
  void _showTokenExpiredDialog() {
    state = state.copyWith(
      errorMessage: 'TOKEN_EXPIRED', // 特殊标记，UI层检测到后显示对话框
    );
  }
  void clearTokenExpiredError() {
    if (state.errorMessage == 'TOKEN_EXPIRED') {
      state = state.copyWith(errorMessage: null);
    }
  }
  Future<void> handleTokenExpired() async {
    vpnPause.cancel();
    await _stopPersonal();
    commonPrint.log('处理token过期，清除认证状态');
    _session++;
    ref.read(profileImportProvider.notifier).clearState();
    ref.read(userInfoProvider.notifier).state = null;
    ref.read(subscriptionInfoProvider.notifier).state = null;
    await XBoardSDK.logout();
    state = const UserAuthState(isInitialized: true);
  }
  Future<bool> autoAuth() async {
    return await quickAuth();
  }
  Future<bool> loginDevice(String value) async {
    if (state.isLoading || state.isAuthenticated ||
        !officialPanel(await XBoardSDK.getCurrentDomain())) {return false;}
    final session=++_session;
    var saved=false;
    state=state.copyWith(isLoading:true,errorMessage:null);
    try {
      await XBoardSDK.acceptDeviceSession(pairSession(value));
      saved=true;
      final user=await XBoardSDK.getUserInfo();
      if(user==null||user.email.isEmpty||session!=_session)throw const PairFailure();
      await _storageService.clearAuthData();
      await _storageService.clearSavedCredentials();
      await _storageService.saveUserEmail(user.email);
      await _storageService.saveUserInfo(user);
      if(session!=_session)throw const PairFailure();
      ref.read(profileImportProvider.notifier).clearState();
      ref.read(userInfoProvider.notifier).state=user;
      ref.read(subscriptionInfoProvider.notifier).state=null;
      state=UserAuthState(isInitialized:true,isAuthenticated:true,email:user.email,userInfo:user);
      await refreshSubscriptionInfo();
      return session==_session && state.isAuthenticated;
    }catch(_){
      if(saved && await XBoardSDK.getAuthToken()==value)await XBoardSDK.logout();
      if(session==_session)state=const UserAuthState(isInitialized:true);
      return false;
    }
  }
  Future<bool> login(String email, String password) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {

      final success = await XBoardSDK.login(email: email, password: password);
      if (success) {
        commonPrint.log('登录成功，authData token已保存到TokenManager，立即获取用户信息');
        await _storageService.saveUserEmail(email);

        // 立即获取用户信息和订阅信息
        try {
          commonPrint.log('开始获取用户信息...');
          final userInfo = await XBoardSDK.getUserInfo();
          commonPrint.log('用户信息API调用完成: ${userInfo != null}');
          if (userInfo != null) {
            ref.read(userInfoProvider.notifier).state = userInfo;
            await _storageService.saveUserInfo(userInfo);

          } else {
            commonPrint.log('警告: getUserInfo返回null');
          }

          commonPrint.log('开始获取订阅信息...');
          final subscriptionInfo = await XBoardSDK.getSubscription();
          commonPrint.log('订阅信息API调用完成: ${subscriptionInfo != null}');
          if (subscriptionInfo != null) {
            ref.read(subscriptionInfoProvider.notifier).state = subscriptionInfo;
            await _storageService.saveSubscriptionInfo(subscriptionInfo);
          } else {
            commonPrint.log('警告: getSubscription返回null');
          }
        } catch (e) {
          commonPrint.log('获取用户/订阅信息失败，但继续登录：${e.runtimeType}');
        }

        commonPrint.log('准备更新状态...');
        final newState = state.copyWith(
          isAuthenticated: true,
          isInitialized: true,
          email: email,
          userInfo: ref.read(userInfoProvider),
          subscriptionInfo: ref.read(subscriptionInfoProvider),
          isLoading: false,
        );
        state = newState;
        return true;
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: '登录失败',
        );
        return false;
      }
    } catch (e) {
      commonPrint.log('登录出错：${e.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage: errorText(e),
      );
      return false;
    }
  }
  Future<bool> register(String email, String password, String? inviteCode, String emailCode) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {

      final result = await XBoardSDK.register(
        email: email,
        password: password,
        inviteCode: inviteCode,
        emailCode: emailCode,
      );
      final success = result != null;
      if (success) {
        commonPrint.log('注册成功');
        await _storageService.saveUserEmail(email);
        state = state.copyWith(isLoading: false);
        return true;
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: '注册失败',
        );
        return false;
      }
    } catch (e) {
      commonPrint.log('注册出错：${e.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage: errorText(e),
      );
      return false;
    }
  }
  Future<bool> sendVerificationCode(String email) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {

      // 域名服务暂时不支持发送验证码功能
      throw UnimplementedError('发送验证码功能暂时不可用');
    } catch (e) {
      commonPrint.log('发送验证码出错：${e.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage: errorText(e),
      );
      return false;
    }
  }
  Future<bool> resetPassword(String email, String password, String emailCode) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {

      // 使用域名服务的简化重置密码功能，只需要邮箱
      final result = await XBoardSDK.resetPassword(email: email, password: password, emailCode: emailCode);
      final success = result;
      if (success) {
        commonPrint.log('密码重置邮件发送成功');
        state = state.copyWith(isLoading: false);
        return true;
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: '密码重置失败',
        );
        return false;
      }
    } catch (e) {
      commonPrint.log('重置密码出错：${e.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage: errorText(e),
      );
      return false;
    }
  }
  Future<void> refreshSubscriptionInfoAfterPayment() => refreshSubscriptionInfo();

  Future<void> refreshSubscriptionInfo({bool importProfile = true}) async {
    if (!state.isAuthenticated) {
      return;
    }
    state = state.copyWith(isLoading: true, errorMessage: null);
    final session = _session;
    try {
      commonPrint.log('刷新订阅信息...');
      final subscriptionData = await XBoardSDK.getSubscription();
      if (session != _session) return;
      UserInfoData? userInfo;
      try {
        userInfo = await XBoardSDK.getUserInfo();
        if (session != _session) return;
        if (userInfo != null) {
          await _storageService.saveUserInfo(userInfo);
          if (session != _session) return;
          ref.read(userInfoProvider.notifier).state = userInfo;
        }
      } catch (e) {
        commonPrint.log('获取用户详细信息失败：${e.runtimeType}');
      }

      if (subscriptionData != null) {
        await _storageService.saveSubscriptionInfo(subscriptionData);
        if (session != _session) return;
        ref.read(subscriptionInfoProvider.notifier).state = subscriptionData;
      }

      if (session != _session) return;
      state = state.copyWith(
        userInfo: userInfo,
        subscriptionInfo: subscriptionData,
        isLoading: false,
      );
      commonPrint.log('订阅信息已刷新');

      if (!importProfile) return;
      // 手动刷新可跳过短时间内的成功结果缓存。
      if (subscriptionData?.subscribeUrl?.isNotEmpty == true) {
        commonPrint.log('[手动刷新] 使用强制刷新模式，跳过重复检测');
        await ref.read(profileImportProvider.notifier).importSubscription(
          subscriptionData!.subscribeUrl!,
          forceRefresh: true,
        );
      } else {
        commonPrint.log('[手动刷新] 订阅链接为空，跳过导入');
      }
    } catch (e) {
      if (session != _session) return;
      commonPrint.log('刷新订阅信息出错：${e.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage: errorText(e),
      );
    }
  }
  Future<void> refreshUserInfo() async {
    if (!state.isAuthenticated) {
      return;
    }
    try {
      commonPrint.log('刷新用户详细信息...');
      final userInfoData = await XBoardSDK.getUserInfo();
      if (userInfoData != null) {
        await _storageService.saveUserInfo(userInfoData);
        ref.read(userInfoProvider.notifier).state = userInfoData;
        state = state.copyWith(userInfo: userInfoData);
        commonPrint.log('用户详细信息已刷新');
      }
    } catch (e) {
      commonPrint.log('刷新用户详细信息出错：${e.runtimeType}');
    }
  }
  Future<void> _stopPersonal() async {
    if (!PersonalS5.active.value) return;
    try { await globalState.appController.stopPersonalS5(); } catch (_) {
      commonPrint.log('自带 S5 断开时发生错误');
    }
  }
  Future<void> logout() async {
    vpnPause.cancel();
    await _stopPersonal();
    commonPrint.log('用户登出');
    _session++;
    ref.read(profileImportProvider.notifier).clearState();
    ref.read(userInfoProvider.notifier).state = null;
    ref.read(subscriptionInfoProvider.notifier).state = null;
    await XBoardSDK.logout();
    await _storageService.clearAuthData();
    state = const UserAuthState(
      isInitialized: true, // 登出后保持初始化状态，只重置认证信息
    );
  }
  String? get currentAuthToken => null; // Token管理已委托给域名服务
  bool get isAuthenticated => state.isAuthenticated;
  String? get currentEmail => state.email;
}
final xboardUserAuthProvider = NotifierProvider<XBoardUserAuthNotifier, UserAuthState>(
  XBoardUserAuthNotifier.new,
);
final xboardUserProvider = xboardUserAuthProvider;
extension UserInfoHelpers on WidgetRef {
  UserInfoData? get userInfo => read(userInfoProvider);
  SubscriptionData? get subscriptionInfo => read(subscriptionInfoProvider);
  UserAuthState get userAuthState => read(xboardUserAuthProvider);
  bool get isAuthenticated => read(xboardUserAuthProvider).isAuthenticated;
}

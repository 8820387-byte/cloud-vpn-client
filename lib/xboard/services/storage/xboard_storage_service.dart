/// XBoard 数据存储服务
///
/// 提供XBoard相关数据的存储和读取
library;

import 'dart:convert';
import 'package:fl_clash/common/secret_box.dart';
import 'package:fl_clash/xboard/core/core.dart';
import 'package:fl_clash/xboard/infrastructure/infrastructure.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';

/// XBoard 存储服务
///
/// 负责存储和读取XBoard相关数据，如用户信息、订阅信息等
class XBoardStorageService {
  final StorageInterface _storage;
  final SecretBox _box;

  XBoardStorageService(this._storage, {SecretBox? box})
      : _box = box ?? SecretBox.platform();

  // 存储键定义
  static const String _userEmailKey = 'xboard_user_email';
  static const String _userInfoKey = 'xboard_user_info';
  static const String _subscriptionInfoKey = 'xboard_subscription_info';
  static const String _tunFirstUseKey = 'xboard_tun_first_use_shown';
  static const String _savedEmailKey = 'xboard_saved_email';
  /// 3.1.8 及更早版本保存的明文密码，只用来迁移，不再写入。
  static const String _plainPasswordKey = 'xboard_saved_password';
  static const String _sealedPasswordKey = 'cloud_saved_password_sealed';
  static const String _rememberPasswordKey = 'xboard_remember_password';

  // ===== 用户邮箱 =====

  Future<Result<bool>> saveUserEmail(String email) async {
    return await _storage.setString(_userEmailKey, email);
  }

  Future<Result<String?>> getUserEmail() async {
    return await _storage.getString(_userEmailKey);
  }

  // ===== 用户信息 =====

  Future<Result<bool>> saveUserInfo(UserInfoData userInfo) async {
    try {
      final userInfoJson = jsonEncode(userInfo.toJson());
      return await _storage.setString(_userInfoKey, userInfoJson);
    } catch (e, stackTrace) {
      return Result.failure(XBoardStorageException(
        message: '保存用户信息失败',
        operation: 'write',
        key: _userInfoKey,
        originalError: e,
        stackTrace: stackTrace,
      ));
    }
  }

  Future<Result<UserInfoData?>> getUserInfo() async {
    final result = await _storage.getString(_userInfoKey);
    return result.when(
      success: (userInfoJson) {
        if (userInfoJson == null) return Result.success(null);
        try {
          final Map<String, dynamic> userInfoMap = jsonDecode(userInfoJson);
          return Result.success(UserInfoData.fromJson(userInfoMap));
        } catch (e, stackTrace) {
          return Result.failure(XBoardParseException(
            message: '解析用户信息失败',
            dataType: 'UserInfo',
            originalError: e,
            stackTrace: stackTrace,
          ));
        }
      },
      failure: (error) => Result.failure(error),
    );
  }

  // ===== 订阅信息 =====

  Future<Result<bool>> saveSubscriptionInfo(SubscriptionData subscriptionInfo) async {
    try {
      final subscriptionInfoJson = jsonEncode(subscriptionInfo.toJson());
      return await _storage.setString(_subscriptionInfoKey, subscriptionInfoJson);
    } catch (e, stackTrace) {
      return Result.failure(XBoardStorageException(
        message: '保存订阅信息失败',
        operation: 'write',
        key: _subscriptionInfoKey,
        originalError: e,
        stackTrace: stackTrace,
      ));
    }
  }

  Future<Result<SubscriptionData?>> getSubscriptionInfo() async {
    final result = await _storage.getString(_subscriptionInfoKey);
    return result.when(
      success: (subscriptionInfoJson) {
        if (subscriptionInfoJson == null) return Result.success(null);
        try {
          final Map<String, dynamic> subscriptionInfoMap = jsonDecode(subscriptionInfoJson);
          return Result.success(SubscriptionData.fromJson(subscriptionInfoMap));
        } catch (e, stackTrace) {
          return Result.failure(XBoardParseException(
            message: '解析订阅信息失败',
            dataType: 'SubscriptionInfo',
            originalError: e,
            stackTrace: stackTrace,
          ));
        }
      },
      failure: (error) => Result.failure(error),
    );
  }

  // ===== 认证数据清理 =====

  Future<Result<bool>> clearAuthData() async {
    final results = await Future.wait([
      _storage.remove(_userEmailKey),
      _storage.remove(_userInfoKey),
      _storage.remove(_subscriptionInfoKey),
    ]);
    
    final allSuccess = results.every((r) => r.dataOrNull == true);
    return Result.success(allSuccess);
  }

  // ===== TUN 首次使用标记 =====

  Future<Result<bool>> hasTunFirstUseShown() async {
    final result = await _storage.getBool(_tunFirstUseKey);
    return result.map((value) => value ?? false);
  }

  Future<Result<bool>> markTunFirstUseShown() async {
    return await _storage.setBool(_tunFirstUseKey, true);
  }

  // ===== 登录凭据 =====

  Future<Result<bool>> saveCredentials(
    String email,
    String password,
    bool rememberPassword,
  ) async {
    final results = await Future.wait([
      _storage.setString(_savedEmailKey, email),
      _storage.setBool(_rememberPasswordKey, rememberPassword),
      _savePassword(rememberPassword ? password : ''),
    ]);

    final allSuccess = results.every((r) => r.dataOrNull == true);
    return Result.success(allSuccess);
  }

  /// 加密失败时宁可不保存，绝不退回明文。
  Future<Result<bool>> _savePassword(String password) async {
    await _migrating[_storage];
    await _storage.remove(_plainPasswordKey);
    if (password.isNotEmpty) {
      try {
        final sealed = await _box.seal(password);
        if (sealed != null) return _storage.setString(_sealedPasswordKey, sealed);
      } on Exception catch (e) {
        XBoardLogger.warning('密码未保存：${e.runtimeType}');
      }
    }
    final removed = await _storage.remove(_sealedPasswordKey);
    await _box.forget();
    return password.isEmpty ? removed : Result.success(false);
  }

  /// 把旧版本留下的明文密码换成密文。启动时调用一次即可，可重复执行。
  Future<void> migrateSavedPassword() => _migrating[_storage] ??=
      _migrate().whenComplete(() => _migrating[_storage] = null);

  static final _migrating = Expando<Future<void>>();

  Future<void> _migrate() async {
    final plain = (await _storage.getString(_plainPasswordKey)).dataOrNull;
    if (plain == null) return;
    if (plain.isNotEmpty) {
      final String? sealed;
      try {
        sealed = await _box.seal(plain);
      } on Exception catch (e) {
        // 系统加密服务暂时不可用，下次启动再试。
        XBoardLogger.warning('密码加密迁移未完成：${e.runtimeType}');
        return;
      }
      if (sealed != null) {
        final saved = await _storage.setString(_sealedPasswordKey, sealed);
        if (saved.dataOrNull != true) return;
      }
    }
    await _storage.remove(_plainPasswordKey);
  }

  Future<Result<Map<String, dynamic>>> getSavedCredentials() async {
    return Result.success({
      'email': await getSavedEmail(),
      'password': await getSavedPassword(),
      'rememberPassword': await getRememberPassword(),
    });
  }

  // 便捷方法：获取单个保存的凭据字段
  Future<String?> getSavedEmail() async {
    final result = await _storage.getString(_savedEmailKey);
    return result.dataOrNull;
  }

  Future<String?> getSavedPassword() async {
    await migrateSavedPassword();
    final sealed = (await _storage.getString(_sealedPasswordKey)).dataOrNull;
    if (sealed != null && sealed.isNotEmpty) return _box.open(sealed);
    // 迁移还没成功时先用旧值，避免用户被迫重新输入。
    return (await _storage.getString(_plainPasswordKey)).dataOrNull;
  }

  Future<bool> getRememberPassword() async {
    final result = await _storage.getBool(_rememberPasswordKey);
    return result.dataOrNull ?? false;
  }

  Future<Result<bool>> clearSavedCredentials() async {
    final results = await Future.wait([
      _storage.remove(_savedEmailKey),
      _savePassword(''),
      _storage.remove(_rememberPasswordKey),
    ]);
    
    final allSuccess = results.every((r) => r.dataOrNull == true);
    return Result.success(allSuccess);
  }
}


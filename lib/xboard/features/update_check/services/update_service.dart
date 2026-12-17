import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/core/core.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../models/update_models.dart';
import 'update_security.dart';

typedef UpdateUrlsProvider = Future<List<String>> Function();
typedef RuntimeIdentityProvider = Future<AppRuntimeIdentity> Function();

class UpdateService {
  static const _compiledBaseUrl =
      String.fromEnvironment('CLOUD_UPDATE_BASE_URL');

  static bool get hasUpdateSource =>
      _compiledBaseUrl.isNotEmpty ||
      (XBoardConfig.isInitialized && XBoardConfig.allUpdateUrls.isNotEmpty);

  final Dio _dio;
  final UpdateUrlsProvider? _urlsProvider;
  final RuntimeIdentityProvider? _identityProvider;
  final String _publicKeyHex;
  final bool allowLoopbackHttp;

  UpdateService({
    Dio? dio,
    UpdateUrlsProvider? urlsProvider,
    RuntimeIdentityProvider? identityProvider,
    String? publicKeyHex,
    this.allowLoopbackHttp = false,
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 15),
                validateStatus: (status) => status != null && status < 600,
              ),
            ),
        _urlsProvider = urlsProvider,
        _identityProvider = identityProvider,
        _publicKeyHex =
            publicKeyHex ?? UpdatePublicKeyConfig.defaultPublicKeyHex;

  Future<List<String>> getAllServerUrls() async {
    if (_urlsProvider != null) {
      final urls = await _urlsProvider!();
      if (urls.isEmpty) {
        throw const UpdateSecurityException('NO_UPDATE_SOURCE', '未配置可用的更新源');
      }
      return urls;
    }
    // A compiled signed feed never falls back to a website's unsigned protocol.
    if (_compiledBaseUrl.isNotEmpty) {
      if (_publicKeyHex.isEmpty) {
        throw const UpdateSecurityException('MISSING_PUBLIC_KEY', '未配置更新验签公钥');
      }
      return const [_compiledBaseUrl];
    }
    final configUrls = XBoardConfig.isInitialized
        ? XBoardConfig.allUpdateUrls
        : const <String>[];
    if (configUrls.isEmpty) {
      throw const UpdateSecurityException('NO_UPDATE_SOURCE', '未配置可用的更新源');
    }
    return configUrls;
  }

  Future<AppRuntimeIdentity> getRuntimeIdentity() async {
    if (_identityProvider != null) {
      return await _identityProvider!();
    }
    final packageInfo = await PackageInfo.fromPlatform();
    final buildNumber = int.tryParse(packageInfo.buildNumber) ?? 0;
    final platform = _getPlatformName();
    final arch = architectureForAbi(Abi.current());
    final channel = _detectChannel();
    final installType = _detectInstallType(platform);

    return AppRuntimeIdentity(
      versionName: packageInfo.version,
      buildNumber: buildNumber,
      platform: platform,
      arch: arch,
      channel: channel,
      installType: installType,
    );
  }

  Future<String> getCurrentVersion() async {
    final identity = await getRuntimeIdentity();
    return identity.versionName;
  }

  /// 带多源容灾降级的更新检查（优先尝试主源，失败自动切换备用源）
  Future<UpdateCheckResult> checkForUpdatesWithFallback() async {
    final serverUrls = await getAllServerUrls();
    final identity = await getRuntimeIdentity();
    Object? lastError;

    for (var i = 0; i < serverUrls.length; i++) {
      final baseUrl = serverUrls[i].trim().replaceAll(RegExp(r'/+$'), '');
      try {
        XBoardLogger.info('尝试更新源 ${i + 1}/${serverUrls.length}');
        return await _checkFromSingleServer(baseUrl, identity);
      } catch (e) {
        lastError = e;
        XBoardLogger.error('更新源 ${i + 1} 失败', e.runtimeType);
        // 安全校验拒绝（验签失败、渠道不符、降级或篡改）不应静默忽略，但如果还有备用源可尝试
        if (i == serverUrls.length - 1) {
          rethrow;
        }
      }
    }

    throw lastError ??
        const UpdateSecurityException('ALL_SOURCES_FAILED', '所有更新源均不可用');
  }

  Future<UpdateCheckResult> checkForUpdates() => checkForUpdatesWithFallback();

  Future<UpdateCheckResult> _checkFromSingleServer(
    String serverUrl,
    AppRuntimeIdentity identity,
  ) async {
    final baseUri = UpdateSecurity.validateDownloadUri(
      serverUrl,
      allowLoopbackHttp: allowLoopbackHttp,
    );
    final requestUri = baseUri.replace(
      path: p.posix.join(
          baseUri.path.isEmpty ? '/' : baseUri.path, 'api/v1/check-update'),
      queryParameters: identity.toQueryParameters(),
    );

    final response = await _dio.getUri<ResponseBody>(
      requestUri,
      options: Options(
        headers: const {'Accept': 'application/json'},
        followRedirects: false,
        responseType: ResponseType.stream,
      ),
    );

    final body = response.data;
    if (response.statusCode != 200 || body == null) {
      await body?.stream.listen(null).cancel();
      throw UpdateSecurityException(
        'HTTP_${response.statusCode ?? 0}',
        '更新服务返回 HTTP ${response.statusCode ?? "未知状态"}',
      );
    }

    final bytes = <int>[];
    await for (final chunk in body.stream) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const UpdateSecurityException('OVERSIZED_MANIFEST', '更新清单超过大小上限');
      }
      bytes.addAll(chunk);
    }
    final rawData = _normalizeJsonMap(utf8.decode(bytes));
    if (rawData == null) {
      throw const UpdateSecurityException(
          'INVALID_RESPONSE', '更新服务响应不是有效的 JSON 对象');
    }

    // 优先识别 v2 签名清单协议
    if (rawData.containsKey('manifest')) {
      return _parseSignedManifestResponse(
        rawData: rawData,
        identity: identity,
        sourceUrl: serverUrl,
      );
    }

    if (_publicKeyHex.isNotEmpty || rawData.containsKey('signature')) {
      throw const UpdateSecurityException('INVALID_SIGNATURE', '已拒绝未签名的更新清单');
    }
    // 仅未配置签名源的兼容版可展示同源下载页面，旧协议不能强制升级。
    return _parseLegacyResponse(
      rawData: rawData,
      identity: identity,
      sourceUrl: serverUrl,
    );
  }

  UpdateCheckResult _parseSignedManifestResponse({
    required Map<String, dynamic> rawData,
    required AppRuntimeIdentity identity,
    required String sourceUrl,
  }) {
    final manifestRaw = rawData['manifest'];
    final signature = rawData['signature']?.toString() ?? '';
    if (manifestRaw is! Map<String, dynamic>) {
      throw const UpdateSecurityException('INVALID_MANIFEST', '更新清单结构无效');
    }

    if (_publicKeyHex.trim().isEmpty) {
      throw const UpdateSecurityException(
          'MISSING_PUBLIC_KEY', '客户端未配置更新验签公钥，已拒绝不安全更新');
    }

    final sigValid = UpdateSecurity.verifyManifestSignature(
      manifestJson: manifestRaw,
      signatureBase64: signature,
      publicKeyHex: _publicKeyHex,
    );
    if (!sigValid) {
      throw const UpdateSecurityException(
          'INVALID_SIGNATURE', '更新清单数字签名校验失败，已拒绝更新');
    }

    final manifest = SignedUpdateManifest.tryParse(manifestRaw);
    if (manifest == null) {
      throw const UpdateSecurityException(
          'MALFORMED_MANIFEST', '更新清单字段缺失或格式非法');
    }

    // 通道隔离优先拦截（即使版本相同，正式通道也不能接受测试通道清单）
    if (manifest.channel != identity.channel) {
      throw UpdateSecurityException(
        'CHANNEL_MISMATCH',
        '拒绝跨通道更新（当前 ${identity.channel.value}，远端 ${manifest.channel.value}）',
      );
    }

    // 防降级：目标版本不高于当前版本（含实际构建号）时判定为无更新
    final isNewer = UpdateSecurity.isStrictlyNewer(
      currentVersion: identity.versionName,
      currentBuildNumber: identity.buildNumber,
      targetVersion: manifest.latestVersion,
      targetBuildNumber: manifest.buildNumber,
    );
    if (!isNewer) {
      return UpdateCheckResult(
        currentVersion: identity.versionName,
        currentBuildNumber: identity.buildNumber,
        hasUpdate: false,
        latestVersion: manifest.latestVersion,
        latestBuildNumber: manifest.buildNumber,
        updateUrl: '',
        releaseNotes: manifest.releaseNotes,
        forceUpdate: false,
        isLegacyGuidance: false,
        channel: manifest.channel,
        sourceUrl: sourceUrl,
      );
    }

    final artifact = UpdateSecurity.selectVerifiedArtifact(
      manifest: manifest,
      identity: identity,
      allowLoopbackHttp: allowLoopbackHttp,
    );

    return UpdateCheckResult(
      currentVersion: identity.versionName,
      currentBuildNumber: identity.buildNumber,
      hasUpdate: true,
      latestVersion: manifest.latestVersion,
      latestBuildNumber: manifest.buildNumber,
      updateUrl: artifact.downloadUrl,
      releaseNotes: manifest.releaseNotes,
      forceUpdate: manifest.forceUpdate,
      isLegacyGuidance: false,
      channel: manifest.channel,
      artifact: artifact,
      sourceUrl: sourceUrl,
    );
  }

  UpdateCheckResult _parseLegacyResponse({
    required Map<String, dynamic> rawData,
    required AppRuntimeIdentity identity,
    required String sourceUrl,
  }) {
    final latestVersion = rawData['latest_version']?.toString().trim() ?? '';
    final updateAvailable = rawData['update_available'];
    final downloadUrl = rawData['download_url']?.toString().trim() ?? '';
    final releaseNotes = rawData['release_notes']?.toString() ?? '';
    final forceUpdate = rawData['force_update'];

    if (updateAvailable is! bool || forceUpdate is! bool) {
      throw const UpdateSecurityException(
          'INVALID_LEGACY_SCHEMA', '旧协议响应开关字段必须是布尔值');
    }

    if (!updateAvailable || latestVersion.isEmpty) {
      return UpdateCheckResult(
        currentVersion: identity.versionName,
        currentBuildNumber: identity.buildNumber,
        hasUpdate: false,
        latestVersion: latestVersion,
        updateUrl: '',
        releaseNotes: releaseNotes,
        forceUpdate: false,
        isLegacyGuidance: true,
        sourceUrl: sourceUrl,
      );
    }

    // 即使旧协议返回 update_available=true，也强制做本地版本防降级校验
    final isNewer = UpdateSecurity.isStrictlyNewer(
      currentVersion: identity.versionName,
      currentBuildNumber: identity.buildNumber,
      targetVersion: latestVersion,
    );
    if (!isNewer) {
      return UpdateCheckResult(
        currentVersion: identity.versionName,
        currentBuildNumber: identity.buildNumber,
        hasUpdate: false,
        latestVersion: latestVersion,
        updateUrl: '',
        releaseNotes: releaseNotes,
        forceUpdate: false,
        isLegacyGuidance: true,
        sourceUrl: sourceUrl,
      );
    }

    if (downloadUrl.isEmpty) {
      throw const UpdateSecurityException('MISSING_DOWNLOAD_URL', '旧协议未提供下载地址');
    }
    final link = UpdateSecurity.validateDownloadUri(
      downloadUrl,
      allowLoopbackHttp: allowLoopbackHttp,
    );
    if (link.origin != Uri.parse(sourceUrl).origin) {
      throw const UpdateSecurityException(
          'UNTRUSTED_LEGACY_URL', '拒绝旧协议的跨站更新链接');
    }

    return UpdateCheckResult(
      currentVersion: identity.versionName,
      currentBuildNumber: identity.buildNumber,
      hasUpdate: true,
      latestVersion: latestVersion,
      updateUrl: downloadUrl,
      releaseNotes: releaseNotes,
      forceUpdate: false,
      isLegacyGuidance: true,
      sourceUrl: sourceUrl,
    );
  }

  Map<String, dynamic>? _normalizeJsonMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.map((k, v) => MapEntry(k.toString(), v));
    if (data is String && data.trim().isNotEmpty) {
      try {
        final decoded = json.decode(data);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static String _getPlatformName() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  // Match the running package, including split Android APKs and Windows on ARM.
  static String architectureForAbi(Abi abi) => switch (abi) {
        Abi.androidArm => 'armeabi-v7a',
        Abi.androidArm64 => 'arm64-v8a',
        Abi.androidX64 => 'x86_64',
        Abi.androidIA32 => 'x86',
        Abi.windowsArm64 || Abi.macosArm64 || Abi.linuxArm64 => 'arm64',
        Abi.windowsX64 || Abi.macosX64 || Abi.linuxX64 => 'x64',
        _ => 'unknown',
      };

  static UpdateChannel _detectChannel() {
    const env = String.fromEnvironment('APP_ENV', defaultValue: 'stable');
    const raw = String.fromEnvironment(
      'CLOUD_UPDATE_CHANNEL',
      defaultValue: env == 'pre' ? 'test' : 'stable',
    );
    final channel = UpdateChannel.tryParse(raw);
    if (channel == null || (env == 'pre' && channel == UpdateChannel.stable)) {
      throw const UpdateSecurityException('CHANNEL_MISMATCH', '更新通道配置错误');
    }
    return channel;
  }

  static UpdateInstallType _detectInstallType(String platform) {
    const compiled =
        String.fromEnvironment('CLOUD_INSTALL_TYPE', defaultValue: '');
    final fromEnv = UpdateInstallType.tryParse(compiled);
    if (fromEnv != null) return fromEnv;

    if (platform == 'android') return UpdateInstallType.androidApk;
    if (platform == 'macos') return UpdateInstallType.macosDmg;
    if (platform == 'windows') {
      try {
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        if (Directory(exeDir)
            .listSync(followLinks: false)
            .whereType<File>()
            .any(
              (file) => RegExp(r'^unins[0-9]+\.exe$', caseSensitive: false)
                  .hasMatch(p.basename(file.path)),
            )) {
          return UpdateInstallType.windowsInstaller;
        }
        return UpdateInstallType.windowsPortable;
      } catch (_) {
        return UpdateInstallType.unknown;
      }
    }
    return UpdateInstallType.unknown;
  }
}

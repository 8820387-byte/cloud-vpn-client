import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart';

import '../models/update_models.dart';

class UpdateSecurityException implements Exception {
  final String code;
  final String message;

  const UpdateSecurityException(this.code, this.message);

  @override
  String toString() => 'UpdateSecurityException($code): $message';
}

/// 客户端内置验签公钥（ECDSA P-256，仅包含公开坐标，绝不含私钥或仓库 Token）。
/// 正式上线前通过构建参数 CLOUD_UPDATE_PUBKEY_HEX 注入生产公钥；
/// 未注入时默认占位公钥仅允许由显式测试注入覆盖。
class UpdatePublicKeyConfig {
  static const String _compiledPubKeyHex = String.fromEnvironment(
    'CLOUD_UPDATE_PUBKEY_HEX',
    defaultValue: '',
  );

  /// 65 字节未压缩 secp256r1 公钥十六进制（04 || X(32B) || Y(32B)）
  static String get defaultPublicKeyHex => _compiledPubKeyHex;
}

class UpdateSecurity {
  static final ECDomainParameters _p256 = ECCurve_secp256r1();

  /// 生成 ECDSA P-256 密钥对（用于本地模拟服务与自动化测试）
  static ({String publicKeyHex, String privateKeyHex}) generateTestKeyPair() {
    final secureRandom = FortunaRandom();
    final rng = Random.secure();
    final seed = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    secureRandom.seed(KeyParameter(seed));

    final keyGen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_p256), secureRandom));
    final pair = keyGen.generateKeyPair();
    final pub = pair.publicKey as ECPublicKey;
    final priv = pair.privateKey as ECPrivateKey;

    final pubBytes = pub.Q!.getEncoded(false);
    final pubHex = _bytesToHex(pubBytes);
    final privHex = priv.d!.toRadixString(16).padLeft(64, '0');
    return (publicKeyHex: pubHex, privateKeyHex: privHex);
  }

  /// 对规范化 JSON 清单生成 ECDSA P-256 / SHA-256 签名（Base64，r(32B) || s(32B)）
  static String signManifestJson(Map<String, dynamic> manifestJson, String privateKeyHex) {
    final canonicalBytes = utf8.encode(canonicalJsonEncode(manifestJson));
    final d = BigInt.parse(privateKeyHex, radix: 16);
    final privKey = ECPrivateKey(d, _p256);

    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter<ECPrivateKey>(privKey));
    final sig = signer.generateSignature(Uint8List.fromList(canonicalBytes)) as ECSignature;
    final raw = Uint8List(64);
    raw.setRange(0, 32, _bigIntToFixedBytes(sig.r, 32));
    raw.setRange(32, 64, _bigIntToFixedBytes(sig.s, 32));
    return base64Encode(raw);
  }

  /// 使用内置或注入的 ECDSA P-256 公钥校验清单签名
  static bool verifyManifestSignature({
    required Map<String, dynamic> manifestJson,
    required String signatureBase64,
    required String publicKeyHex,
  }) {
    if (publicKeyHex.trim().isEmpty || signatureBase64.trim().isEmpty) {
      return false;
    }
    try {
      final pubBytes = _hexToBytes(publicKeyHex.trim());
      if (pubBytes.length != 65 || pubBytes[0] != 0x04) {
        return false;
      }
      final sigBytes = base64Decode(signatureBase64.trim());
      if (sigBytes.length != 64) {
        return false;
      }

      final q = _p256.curve.decodePoint(pubBytes);
      if (q == null) return false;
      final pubKey = ECPublicKey(q, _p256);

      final r = _bytesToBigInt(sigBytes.sublist(0, 32));
      final s = _bytesToBigInt(sigBytes.sublist(32, 64));
      if (r <= BigInt.zero || s <= BigInt.zero || r >= _p256.n || s >= _p256.n) {
        return false;
      }

      final canonicalBytes = utf8.encode(canonicalJsonEncode(manifestJson));
      final verifier = ECDSASigner(SHA256Digest())
        ..init(false, PublicKeyParameter<ECPublicKey>(pubKey));
      return verifier.verifySignature(
        Uint8List.fromList(canonicalBytes),
        ECSignature(r, s),
      );
    } catch (_) {
      return false;
    }
  }

  /// 递归按 key 字典序规范化 JSON，确保跨语言/跨端签名一致
  static String canonicalJsonEncode(Object? value) {
    return json.encode(_canonicalize(value));
  }

  static Object? _canonicalize(Object? value) {
    if (value is Map) {
      final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
      final result = <String, Object?>{};
      for (final key in sortedKeys) {
        result[key] = _canonicalize(value[key]);
      }
      return result;
    }
    if (value is List) {
      return value.map(_canonicalize).toList();
    }
    return value;
  }

  /// 严格 URL 安全校验：强制 HTTPS，不允许内嵌凭据；仅在显式开启本地测试时放行回环 HTTP
  static Uri validateDownloadUri(
    String rawUrl, {
    bool allowLoopbackHttp = false,
  }) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const UpdateSecurityException('INVALID_URL', '更新地址格式无效');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const UpdateSecurityException('URL_CREDENTIALS_FORBIDDEN', '更新地址不允许携带凭据或令牌');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') {
      return uri;
    }
    if (scheme == 'http' && allowLoopbackHttp && _isLoopbackHost(uri.host)) {
      return uri;
    }
    throw UpdateSecurityException(
      'HTTPS_REQUIRED',
      '更新地址必须使用 HTTPS 协议：$rawUrl',
    );
  }

  static bool _isLoopbackHost(String host) {
    final lower = host.toLowerCase();
    return lower == '127.0.0.1' || lower == 'localhost' || lower == '::1';
  }

  /// 解析 SemVer 主版本号 (major, minor, patch)
  static List<int>? parseSemVer(String version) {
    final clean = version.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    final parts = clean.split('.');
    if (parts.isEmpty || parts.length > 4) return null;
    final nums = <int>[];
    for (final part in parts) {
      final parsed = int.tryParse(part);
      if (parsed == null || parsed < 0) return null;
      nums.add(parsed);
    }
    while (nums.length < 3) {
      nums.add(0);
    }
    return nums;
  }

  /// 比较版本名（返回 >0 表示 a > b，0 相等，<0 表示 a < b）
  static int compareVersionNames(String a, String b) {
    final pa = parseSemVer(a);
    final pb = parseSemVer(b);
    if (pa == null || pb == null) {
      throw UpdateSecurityException('INVALID_VERSION', '无法解析版本号：$a / $b');
    }
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// 防降级判断：仅当目标版本名更高，或版本名相同且实际 buildNumber 严格更大时才允许升级
  static bool isStrictlyNewer({
    required String currentVersion,
    required int currentBuildNumber,
    required String targetVersion,
    int? targetBuildNumber,
  }) {
    final cmp = compareVersionNames(targetVersion, currentVersion);
    if (cmp < 0) return false;
    if (cmp > 0) {
      // 如果提供了构建号，不允许出现版本号上升但构建号倒退（防止 Android 覆盖安装失败或伪造版本）
      if (targetBuildNumber != null && targetBuildNumber <= currentBuildNumber) {
        return false;
      }
      return true;
    }
    if (targetBuildNumber != null) {
      return targetBuildNumber > currentBuildNumber;
    }
    return false;
  }

  /// 通道隔离与产物精确匹配
  static UpdateArtifact selectVerifiedArtifact({
    required SignedUpdateManifest manifest,
    required AppRuntimeIdentity identity,
    bool allowLoopbackHttp = false,
  }) {
    // 1. 通道严格隔离：正式通道绝不接受 beta/test 清单
    if (manifest.channel != identity.channel) {
      throw UpdateSecurityException(
        'CHANNEL_MISMATCH',
        '更新通道不匹配（当前 ${identity.channel.value}，清单 ${manifest.channel.value}）',
      );
    }

    // 2. 精确匹配平台、架构、安装方式、通道
    final matched = manifest.artifacts.where((a) {
      return a.platform == identity.platform.toLowerCase() &&
          a.arch == identity.arch.toLowerCase() &&
          a.installType == identity.installType &&
          a.channel == identity.channel;
    }).toList();

    if (matched.isEmpty) {
      throw UpdateSecurityException(
        'NO_MATCHING_ARTIFACT',
        '未找到适配当前设备（${identity.platform}/${identity.arch}/${identity.installType.value}/${identity.channel.value}）的更新包',
      );
    }
    if (matched.length > 1) {
      throw const UpdateSecurityException(
        'AMBIGUOUS_ARTIFACT',
        '更新清单中存在多个重复产物，已拒绝安装',
      );
    }

    final artifact = matched.single;
    validateDownloadUri(artifact.downloadUrl, allowLoopbackHttp: allowLoopbackHttp);

    // 3. 若当前端与产物均携带签名指纹，提前拦截签名不符包
    if (identity.signingCertSha256 != null &&
        identity.signingCertSha256!.isNotEmpty &&
        artifact.signingCertSha256 != null &&
        artifact.signingCertSha256!.isNotEmpty &&
        identity.signingCertSha256!.toLowerCase() != artifact.signingCertSha256!.toLowerCase()) {
      throw const UpdateSecurityException(
        'SIGNING_CERT_MISMATCH',
        '更新包签名证书指纹与当前应用不一致，已拒绝更新',
      );
    }

    return artifact;
  }

  /// 校验已下载文件的实际字节大小与 SHA-256 摘要
  static Future<String> verifyFileIntegrity({
    required File file,
    required int expectedSize,
    required String expectedSha256,
  }) async {
    if (!await file.exists()) {
      throw const UpdateSecurityException('FILE_MISSING', '更新文件不存在');
    }
    final actualSize = await file.length();
    if (actualSize != expectedSize) {
      throw UpdateSecurityException(
        'SIZE_MISMATCH',
        '更新文件大小不匹配（期望 $expectedSize 字节，实际 $actualSize 字节）',
      );
    }
    final digest = await crypto.sha256.bind(file.openRead()).first;
    final actualHash = digest.toString().toLowerCase();
    if (actualHash != expectedSha256.trim().toLowerCase()) {
      throw const UpdateSecurityException(
        'SHA256_MISMATCH',
        '更新文件 SHA-256 校验失败，文件可能已损坏或被篡改',
      );
    }
    return actualHash;
  }

  /// 校验 Windows 便携版 ZIP 无路径穿越（Zip Slip 防护）且非空
  static Archive validatePortableZipBytes(List<int> zipBytes, String stagingDir) {
    final archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
    if (archive.isEmpty) {
      throw const UpdateSecurityException('EMPTY_ARCHIVE', '便携版更新压缩包为空');
    }
    final normalizedRoot = p.canonicalize(stagingDir);
    for (final entry in archive) {
      final rawName = entry.name.replaceAll('\\', '/');
      if (rawName.startsWith('/') ||
          rawName.contains('..') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(rawName)) {
        throw UpdateSecurityException('ZIP_SLIP_DETECTED', '更新压缩包包含非法路径：$rawName');
      }
      final targetPath = p.canonicalize(p.join(normalizedRoot, rawName));
      if (!p.isWithin(normalizedRoot, targetPath) && targetPath != normalizedRoot) {
        throw UpdateSecurityException('ZIP_SLIP_DETECTED', '更新压缩包路径越界：$rawName');
      }
    }
    return archive;
  }

  static String _bytesToHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    if (clean.length.isOdd) throw const FormatException('Invalid hex length');
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Uint8List _bigIntToFixedBytes(BigInt value, int length) {
    final hex = value.toRadixString(16).padLeft(length * 2, '0');
    return _hexToBytes(hex.substring(hex.length - length * 2));
  }

  static BigInt _bytesToBigInt(Uint8List bytes) {
    return BigInt.parse(_bytesToHex(bytes), radix: 16);
  }
}

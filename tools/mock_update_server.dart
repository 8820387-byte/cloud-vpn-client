import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:fl_clash/xboard/features/update_check/services/update_security.dart';

/// 本地模拟更新服务器（仅绑定 127.0.0.1），支持旧版引导协议与新版 ECDSA 签名清单全场景复现。
///
/// 独立运行示例：
///   dart run tools/mock_update_server.dart --port=18900 --scenario=v2_signed_update
class LocalMockUpdateServer {
  HttpServer? _server;
  final String publicKeyHex;
  final String privateKeyHex;
  String scenario;
  Duration artificialDelay;
  int requestCount = 0;
  final List<Uri> receivedRequests = [];

  final Map<String, List<int>> _hostedFiles = {};

  LocalMockUpdateServer._({
    required this.publicKeyHex,
    required this.privateKeyHex,
    required this.scenario,
    required this.artificialDelay,
  });

  static Future<LocalMockUpdateServer> start({
    int port = 0,
    String scenario = 'v2_signed_update',
    Duration artificialDelay = Duration.zero,
    String? androidCertSha256,
  }) async {
    final keys = UpdateSecurity.generateTestKeyPair();
    final instance = LocalMockUpdateServer._(
      publicKeyHex: keys.publicKeyHex,
      privateKeyHex: keys.privateKeyHex,
      scenario: scenario,
      artificialDelay: artificialDelay,
    );
    instance._initDefaultArtifacts(androidCertSha256: androidCertSha256);
    instance._server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    instance._server!.listen(instance._handleRequest);
    return instance;
  }

  String get baseUrl => 'http://127.0.0.1:${_server!.port}';

  void registerHostedFile(String fileName, List<int> bytes) {
    _hostedFiles[fileName] = bytes;
  }

  List<int> getHostedFileBytes(String fileName) => _hostedFiles[fileName]!;

  String sha256Of(String fileName) =>
      crypto.sha256.convert(_hostedFiles[fileName]!).toString().toLowerCase();

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }

  void _initDefaultArtifacts({String? androidCertSha256}) {
    // 构造一个合法的 Windows 便携版测试 ZIP（含模拟新版可执行文件与数据标记）
    final zipArchive = Archive()
      ..addFile(ArchiveFile('Cloud-Windows-x64/Flclash.exe', 18, utf8.encode('CLOUD_WIN_EXE_262!')))
      ..addFile(ArchiveFile('Cloud-Windows-x64/version.txt', 16, utf8.encode('2.6.2+2026121701')))
      ..addFile(ArchiveFile('Cloud-Windows-x64/data/flutter_assets.bin', 12, utf8.encode('ASSETS_V262!')))
      ..addFile(ArchiveFile('Cloud-Windows-x64/user_data/should_not_overwrite.txt', 10, utf8.encode('FROM_ZIP!!')));
    final portableZipBytes = ZipEncoder().encode(zipArchive)!;

    // 构造模拟 Windows 安装器 exe 与 Android APK 载荷
    final winInstallerBytes = utf8.encode('FAKE_CLOUD_INNO_INSTALLER_2.6.2_PAYLOAD_${"A" * 2048}');
    final androidApkBytes = utf8.encode('FAKE_CLOUD_ANDROID_ARM64_APK_2.6.2_${"B" * 2048}');

    _hostedFiles['Cloud-2.6.2-windows-portable.zip'] = portableZipBytes;
    _hostedFiles['Cloud-2.6.2-windows-setup.exe'] = winInstallerBytes;
    _hostedFiles['Cloud-2.6.2-android-arm64.apk'] = androidApkBytes;
    _androidCertSha256 = androidCertSha256 ??
        '0a32ac3a541541a0b0154b8232b911264becac91574ef7e5c68f6f991bd8f023';
  }

  late String _androidCertSha256;

  Future<void> _handleRequest(HttpRequest request) async {
    requestCount++;
    receivedRequests.add(request.uri);

    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }

    final path = request.uri.path;
    if (path == '/api/v1/check-update') {
      await _handleCheckUpdate(request);
      return;
    }

    if (path == '/downloads/choose') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write('<html><body><h1>Cloud. 官方可信版本选择页</h1></body></html>');
      await request.response.close();
      return;
    }

    if (path.startsWith('/files/')) {
      final fileName = path.substring('/files/'.length);
      await _handleDownloadFile(request, fileName);
      return;
    }

    request.response.statusCode = HttpStatus.notFound;
    request.response.write('Not Found');
    await request.response.close();
  }

  Future<void> _handleCheckUpdate(HttpRequest request) async {
    final activeScenario = request.uri.queryParameters['scenario'] ?? scenario;

    if (activeScenario == 'http_404') {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('{"error":"not_found"}');
      await request.response.close();
      return;
    }

    if (activeScenario == 'server_500') {
      request.response
        ..statusCode = HttpStatus.internalServerError
        ..write('{"error":"internal_error"}');
      await request.response.close();
      return;
    }

    if (activeScenario == 'malformed_json') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write('{not valid json');
      await request.response.close();
      return;
    }

    if (activeScenario == 'timeout') {
      await Future<void>.delayed(const Duration(seconds: 30));
      try {
        request.response.statusCode = HttpStatus.gatewayTimeout;
        await request.response.close();
      } catch (_) {}
      return;
    }

    // 旧协议场景
    if (activeScenario == 'v1_legacy_update') {
      await _writeJson(request.response, {
        'latest_version': '2.6.2',
        'update_available': true,
        'download_url': '$baseUrl/downloads/choose',
        'release_notes': '首次安全引导升级：请前往可信下载页选择与当前系统匹配的版本。',
        'force_update': false,
      });
      return;
    }

    if (activeScenario == 'v1_same_version') {
      await _writeJson(request.response, {
        'latest_version': '2.6.1',
        'update_available': true, // 故意给 true，测试客户端防降级/同版本过滤
        'download_url': '$baseUrl/downloads/choose',
        'release_notes': '同版本不应提示',
        'force_update': false,
      });
      return;
    }

    if (activeScenario == 'v1_older_version') {
      await _writeJson(request.response, {
        'latest_version': '2.5.9',
        'update_available': true, // 故意给 true，测试客户端拒绝更旧版本
        'download_url': '$baseUrl/downloads/choose',
        'release_notes': '更旧版本不应提示',
        'force_update': false,
      });
      return;
    }

    // 新协议 v2 签名清单场景
    final channel = activeScenario == 'v2_wrong_channel' ? 'test' : 'stable';
    final targetVersion = activeScenario == 'v2_downgrade'
        ? '2.6.0'
        : (activeScenario == 'v2_same_build' ? '2.6.1' : '2.6.2');
    final targetBuild = activeScenario == 'v2_downgrade'
        ? 2025091000
        : (activeScenario == 'v2_same_build' ? 2025091115 : 2026121701);

    final artifacts = <Map<String, dynamic>>[
      {
        'platform': 'windows',
        'arch': 'x64',
        'install_type': 'portable',
        'channel': channel,
        'file_name': 'Cloud-2.6.2-windows-portable.zip',
        'download_url': '$baseUrl/files/Cloud-2.6.2-windows-portable.zip',
        'size': _hostedFiles['Cloud-2.6.2-windows-portable.zip']!.length,
        'sha256': sha256Of('Cloud-2.6.2-windows-portable.zip'),
      },
      {
        'platform': 'windows',
        'arch': 'x64',
        'install_type': 'installer',
        'channel': channel,
        'file_name': 'Cloud-2.6.2-windows-setup.exe',
        'download_url': '$baseUrl/files/Cloud-2.6.2-windows-setup.exe',
        'size': _hostedFiles['Cloud-2.6.2-windows-setup.exe']!.length,
        'sha256': sha256Of('Cloud-2.6.2-windows-setup.exe'),
      },
      {
        'platform': 'android',
        'arch': 'arm64-v8a',
        'install_type': 'apk',
        'channel': channel,
        'file_name': 'Cloud-2.6.2-android-arm64.apk',
        'download_url': '$baseUrl/files/Cloud-2.6.2-android-arm64.apk',
        'size': _hostedFiles['Cloud-2.6.2-android-arm64.apk']!.length,
        'sha256': sha256Of('Cloud-2.6.2-android-arm64.apk'),
        'signing_cert_sha256': _androidCertSha256,
      },
    ];

    final manifest = <String, dynamic>{
      'manifest_version': 2,
      'channel': channel,
      'latest_version': targetVersion,
      'build_number': targetBuild,
      'min_supported_build': 2025091115,
      'force_update': false,
      'release_notes': '1. 支持安全应用内自动更新\n2. 保留登录、订阅与独享 S5 固定出口保护',
      'artifacts': artifacts,
    };

    var signature = UpdateSecurity.signManifestJson(manifest, privateKeyHex);
    if (activeScenario == 'v2_bad_signature') {
      // 篡改清单内容但不重签，验证客户端验签拒绝
      manifest['release_notes'] = '已被中间人篡改的发布说明';
    } else if (activeScenario == 'v2_corrupted_sig') {
      signature = base64Encode(List<int>.filled(64, 7));
    }

    await _writeJson(request.response, {
      'manifest': manifest,
      'signature': signature,
    });
  }

  Future<void> _handleDownloadFile(HttpRequest request, String fileName) async {
    final bytes = _hostedFiles[fileName];
    if (bytes == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    if (scenario == 'v2_tampered_binary') {
      final tampered = List<int>.from(bytes);
      tampered[0] = (tampered[0] + 1) & 0xff;
      request.response
        ..statusCode = HttpStatus.ok
        ..contentLength = tampered.length
        ..add(tampered);
      await request.response.close();
      return;
    }

    if (scenario == 'v2_truncated_download') {
      // 发送截断的残缺包体（仅一半字节），模拟下载中断导致包体不完整
      final half = bytes.sublist(0, bytes.length ~/ 2);
      request.response
        ..statusCode = HttpStatus.ok
        ..contentLength = half.length
        ..add(half);
      await request.response.close();
      return;
    }

    if (scenario == 'v2_slow_download') {
      request.response.statusCode = HttpStatus.ok;
      request.response.contentLength = bytes.length;
      const chunkSize = 128;
      for (var i = 0; i < bytes.length; i += chunkSize) {
        final end = (i + chunkSize < bytes.length) ? i + chunkSize : bytes.length;
        try {
          request.response.add(bytes.sublist(i, end));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 30));
        } catch (_) {
          return;
        }
      }
      try {
        await request.response.close();
      } catch (_) {}
      return;
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..contentLength = bytes.length
      ..add(bytes);
    await request.response.close();
  }

  Future<void> _writeJson(HttpResponse response, Map<String, dynamic> body) async {
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(json.encode(body));
    await response.close();
  }
}

Future<void> main(List<String> args) async {
  var port = 18900;
  var scenario = 'v2_signed_update';
  for (final arg in args) {
    if (arg.startsWith('--port=')) {
      port = int.tryParse(arg.substring('--port='.length)) ?? port;
    } else if (arg.startsWith('--scenario=')) {
      scenario = arg.substring('--scenario='.length);
    }
  }

  final server = await LocalMockUpdateServer.start(port: port, scenario: scenario);
  stdout.writeln('Cloud. 本地模拟更新服务已启动: ${server.baseUrl}');
  stdout.writeln('当前场景: $scenario');
  stdout.writeln('测试验签公钥 (ECDSA P-256): ${server.publicKeyHex}');
  stdout.writeln('检查更新地址: ${server.baseUrl}/api/v1/check-update?version=2.6.1&platform=windows');
  stdout.writeln('按 Ctrl+C 停止服务');

  await ProcessSignal.sigint.watch().first;
  await server.close();
}

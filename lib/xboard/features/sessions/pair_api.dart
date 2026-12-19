import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:fl_clash/common/private_profile.dart';
import '../../sdk/xboard_sdk.dart';

class PairFailure implements Exception {
  final String message;
  const PairFailure([this.message = '配对已失效，请重新生成二维码。']);
  @override
  String toString() => message;
}

final _handle = RegExp(r'^[A-Za-z0-9_-]{43}$');
const pairPrefix = 'CloudPair:1:';

String pairHandle(Object? value) {
  if (value is! String || !_handle.hasMatch(value)) throw const PairFailure();
  return value;
}

String scanPairCode(String? value) {
  if (value == null || !value.startsWith(pairPrefix)) {
    throw const PairFailure('请扫描 Cloud「登录设备」内生成的二维码。');
  }
  return pairHandle(value.substring(pairPrefix.length));
}

String pairDigits(Object? value) {
  if (value is! String || !RegExp(r'^[0-9]{6}$').hasMatch(value)) {
    throw const PairFailure();
  }
  return value;
}

String pairSession(Object? value) {
  if (value is! String ||
      !RegExp(r'^Bearer [a-zA-Z0-9_-]{32,192}$').hasMatch(value)) {
    throw const PairFailure();
  }
  return value;
}

bool officialPanel(String? value) {
  final panel = Uri.tryParse(value ?? '');
  return panel != null &&
      panel.scheme == 'https' &&
      panel.host == 'cloud.ihezu.me' &&
      panel.port == 443 &&
      panel.userInfo.isEmpty &&
      !panel.hasFragment &&
      !panel.hasQuery;
}

class PairApi {
  String? _owner;
  HttpClient? _active;
  bool _closed = false;
  Future<String> _account() async {
    final raw = await XBoardSDK.getAuthToken();
    if (raw == null ||
        (_owner != null && _owner != raw) ||
        !officialPanel(await XBoardSDK.getCurrentDomain())) {
      throw const PairFailure('当前登录已变化，请重新打开登录设备。');
    }
    _owner = raw;
    return pairSession(raw.startsWith('Bearer ') ? raw : 'Bearer $raw');
  }

  void close() {
    _closed = true;
    _active?.close(force: true);
  }

  Future<Map<String, dynamic>> send(
      String action, Map<String, String> data) async {
    const owners = {'start', 'poll', 'approve', 'cancel'};
    if (_closed || !{...owners, 'claim', 'redeem'}.contains(action)) {
      throw const PairFailure();
    }
    final auth = owners.contains(action) ? await _account() : null;
    for (final host in profileHosts()) {
      if (_closed) throw const PairFailure();
      final client = HttpClient()
        ..badCertificateCallback = null
        ..connectionTimeout = const Duration(seconds: 4);
      _active = client;
      var sent = false;
      try {
        Future<Map<String, dynamic>> call() async {
          final uri = Uri.https(host, '/nft/api/v1/pair/$action');
          final request = await client.postUrl(uri);
          request.followRedirects = false;
          request.headers.contentType = ContentType.json;
          if (auth != null) {
            request.headers.set(HttpHeaders.authorizationHeader, auth);
          }
          request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
          final bytes = utf8.encode(jsonEncode(data));
          request.contentLength = bytes.length;
          sent = true;
          request.add(bytes);
          final res = await request.close();
          if (res.statusCode == 429) throw const PairFailure('操作过于频繁，请稍后再试。');
          if (res.statusCode != 200 ||
              res.contentLength < 1 ||
              res.contentLength > 2048 ||
              res.headers.contentType?.mimeType != 'application/json') {
            throw const PairFailure();
          }
          final decoded = jsonDecode(await utf8.decoder.bind(res).join());
          if (decoded is! Map<String, dynamic>) throw const PairFailure();
          return decoded;
        }

        final result = await call().timeout(const Duration(seconds: 10));
        if (auth != null && auth != await _account()) throw const PairFailure();
        if (_closed) throw const PairFailure();
        return result;
      } on PairFailure {
        rethrow;
      } on TlsException {
        throw const PairFailure('连接验证失败，已停止配对。');
      } on Exception {
        // A lost response must not cause a second approval or redemption.
        if (sent) break;
      } finally {
        client.close(force: true);
        if (identical(client, _active)) _active = null;
      }
    }
    throw const PairFailure('网络暂时不可用，请重新扫码。');
  }

  Future<void> cancel(String id) async {
    try {
      await send('cancel', {'id': id});
    } catch (_) {
    } finally {
      close();
    }
  }
}

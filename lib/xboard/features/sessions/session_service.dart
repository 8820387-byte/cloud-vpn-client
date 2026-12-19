import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import '../../sdk/xboard_sdk.dart' show XBoardSDK;

class SessionFailure implements Exception {
  final String message;
  const SessionFailure(this.message);
  @override
  String toString() => message;
}

class LoginSession {
  final int id;
  final DateTime? lastSeen;
  final DateTime? created;
  final bool current;
  const LoginSession(this.id, this.lastSeen, this.created, this.current);
  static List<LoginSession> parse(Object? data, DateTime now) {
    const error = SessionFailure('暂时无法核对登录记录。');
    if (data is! List) {
      throw error;
    }
    final ids = <int>{};
    final rows = <LoginSession>[];
    for (final e in data) {
      if (e is! Map) {
        throw error;
      }
      final id = int.tryParse(e['id'].toString());
      if (id == null || id < 1 || !ids.add(id)) {
        throw error;
      }
      DateTime? time(String field) {
        final value = e[field];
        if (value == null) {
          return null;
        }
        final result = DateTime.tryParse(value.toString());
        if (result == null) {
          throw error;
        }
        return result.toLocal();
      }

      final expiry = time('expires_at');
      if (expiry != null && !expiry.isAfter(now)) {
        continue;
      }
      rows.add(LoginSession(
          id, time('last_used_at'), time('created_at'), e['current'] == true));
    }
    int stamp(LoginSession s) =>
        (s.lastSeen ?? s.created)?.millisecondsSinceEpoch ?? 0;
    return rows..sort((a, b) => stamp(b).compareTo(stamp(a)));
  }
}

// The server must atomically consume the challenge before enabling this build flag.
const allowLoginQr = bool.fromEnvironment('CLOUD_ONE_TIME_LOGIN');
String checkedLoginLink(Object? value) {
  if (value is! String ||
      !RegExp(r'^https://cloud\.ihezu\.me/#/login\?verify=(?:[a-zA-Z0-9]{32}|[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12})&redirect=dashboard$')
          .hasMatch(value)) {
    throw const SessionFailure('登录链接无效，已停止显示。');
  }
  return value;
}

class SessionService {
  final Dio _client = Dio(BaseOptions(
      baseUrl: 'https://cloud.ihezu.me/api/v1/user/',
      followRedirects: false,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 8)))
    ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => HttpClient()..badCertificateCallback = null);
  String? _owner;
  void dispose() {
    _owner = null;
    _client.close(force: true);
  }

  Future<Object?> _request(String path, [Map<String, dynamic>? body]) async {
    const changed = SessionFailure('登录状态已变化，请返回账户页重新打开。');
    try {
      final raw = await XBoardSDK.getAuthToken();
      if (raw == null || raw.isEmpty || (_owner ?? raw) != raw) {
        throw changed;
      }
      _owner = raw;
      final reply = await _client.request<Object?>(path,
          data: body,
          options: Options(method: body == null ? 'GET' : 'POST', headers: {
            HttpHeaders.cacheControlHeader: 'no-store',
            HttpHeaders.authorizationHeader:
                raw.startsWith('Bearer ') ? raw : 'Bearer $raw'
          }));
      if (await XBoardSDK.getAuthToken() != raw) {
        throw changed;
      }
      final obj = reply.data;
      if (reply.statusCode == 200 && obj is Map && obj['data'] != null) {
        return obj['data'];
      }
    } on SessionFailure {
      rethrow;
    } on DioException catch (e) {
      if ([401, 403].contains(e.response?.statusCode)) {
        throw changed;
      }
    } catch (_) {}
    throw const SessionFailure('暂时无法确认登录状态，请刷新后重试。');
  }

  Future<List<LoginSession>> list() async =>
      LoginSession.parse(await _request('getActiveSession'), DateTime.now());
  Future<List<LoginSession>> remove(LoginSession target) async {
    if (target.current || _owner == null) {
      throw const SessionFailure('请在账户页退出当前设备。');
    }
    await _request('removeActiveSession', {'session_id': target.id.toString()});
    final rows = await list();
    if (rows.any((row) => row.id == target.id)) {
      throw const SessionFailure('记录仍然存在，请刷新后重试。');
    }
    return rows;
  }

  Future<String> link() async {
    if (!allowLoginQr) {
      throw const SessionFailure('当前版本未启用扫码登录。');
    }
    return checkedLoginLink(
        await _request('getQuickLoginUrl', {'redirect': 'dashboard'}));
  }
}

extension ReferralRequests on SessionService {
  Future<Object?> inviteInfo() => _request('invite/fetch');
  Future<void> createInvite() async {
    if (await _request('invite/save') != true) {
      throw const SessionFailure('无法生成邀请链接。');
    }
  }

}

import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';

class SessionChanged implements Exception {
  const SessionChanged();
}

/// Separate clients per screen. Authenticated requests stay on the panel.
/// Never follow redirects, log response bodies, or attach auth to gateway queries.
class CustomerApi {
  static const site = 'https://cloud.ihezu.me';
  final _client = Dio(
    BaseOptions(
      baseUrl: site,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      followRedirects: false,
      headers: {HttpHeaders.cacheControlHeader: 'no-store'},
    ),
  )..httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()..badCertificateCallback = null,
    );
  String? _session;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _session = null;
    _client.close(force: true);
  }

  Future<String> _current() async {
    final value = await XBoardSDK.getAuthToken();
    if (_disposed ||
        value == null ||
        value.trim().isEmpty ||
        (_session != null && _session != value)) {
      throw const SessionChanged();
    }
    return _session = value;
  }

  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? fields,
  ]) async {
    final desk =
        path == '/api/cloud-desk/read' || path == '/api/cloud-desk/send';
    if (!desk &&
        !RegExp(
          r'^/api/v1/user/(ticket/(fetch(\?id=[0-9]+)?|save|reply)|order/detail\?trade_no=[a-zA-Z0-9_-]{1,72})$',
        ).hasMatch(path)) {
      throw const FormatException();
    }
    final auth = await _current();
    try {
      final r = await _client.request<Map<String, dynamic>>(
        path,
        data: fields,
        options: Options(
          method: fields == null ? 'GET' : 'POST',
          receiveTimeout: desk ? const Duration(seconds: 42) : null,
          headers: {
            HttpHeaders.authorizationHeader:
                auth.startsWith('Bearer ') ? auth : 'Bearer $auth',
            if (desk) ...{'X-Cloud-Desk': '1', 'Origin': site},
          },
        ),
      );
      await _current();
      final body = r.data;
      if (r.statusCode != 200 ||
          body == null ||
          body['status'] == 'fail' ||
          body['success'] == false ||
          body['data'] == null ||
          body['data'] == false) {
        throw const FormatException();
      }
      return {'success': true, 'data': body['data']};
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const SessionChanged();
      }
      if (code == 429) {
        throw const HttpException('请求过于频繁，请稍后再试');
      }
      if (code != null && code >= 400 && code < 500) {
        final raw = e.response?.data;
        final msg = raw is Map ? raw['message'] : null;
        if (msg is String) {
          final clean = msg.replaceAll(RegExp(r'[\r\n\t<>]+'), ' ').trim();
          if (clean.isNotEmpty && clean.length <= 80) {
            throw HttpException(clean);
          }
        }
      }
      throw const HttpException('Service unavailable');
    }
  }

  Future<(Map<String, dynamic>, DateTime)> gateway(String tradeId) async {
    await _current();
    if (!RegExp(r'^[A-Za-z0-9]{18}$').hasMatch(tradeId)) {
      throw const FormatException();
    }
    final reply = await _client.post<Map<String, dynamic>>(
      '/api/v1/pay/info',
      data: {'trade_id': tradeId},
    );
    await _current();
    final data = reply.data;
    if (reply.statusCode != 200 || data == null || data['status_code'] != 200) {
      throw const FormatException();
    }
    final date = reply.headers.value(HttpHeaders.dateHeader);
    return (
      data['data'] as Map<String, dynamic>,
      date == null ? DateTime.now() : HttpDate.parse(date),
    );
  }
}

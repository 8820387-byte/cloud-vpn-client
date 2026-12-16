import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import '../../sdk/xboard_sdk.dart' show XBoardSDK;
import 's5_models.dart';

class S5Error implements Exception {
  final String message;
  const S5Error(this.message);
  @override
  String toString() => message;
}

class S5Service {
  final Dio _dio = Dio(BaseOptions(
    baseUrl: 'https://cloud.ihezu.me/buy/api/',
    followRedirects: false,
    connectTimeout: const Duration(seconds: 12),
    receiveTimeout: const Duration(seconds: 25),
  ))
    ..httpClientAdapter = IOHttpClientAdapter(createHttpClient: () {
      // Do not inherit any permissive certificate callback for private orders.
      return HttpClient()..badCertificateCallback = null;
    });
  void dispose() => _dio.close(force: true);

  Future<Map> _request(String path,
      {Map<String, dynamic>? body, String? claim}) async {
    final headers = <String, String>{'Cache-Control': 'no-store'};
    if (claim == null) {
      final token = await XBoardSDK.getAuthToken();
      if (token == null || token.isEmpty) throw const S5Error('登录已过期，请重新登录。');
      headers['Authorization'] =
          token.startsWith('Bearer ') ? token : 'Bearer $token';
    } else {
      headers['X-Order-Token'] = claim;
    }
    try {
      final res = await _dio.request<Object?>(path,
          data: body,
          options:
              Options(method: body == null ? 'GET' : 'POST', headers: headers));
      if (res.data is! Map) throw const S5Error('独享服务返回格式异常，请稍后刷新。');
      return res.data as Map;
    } on DioException catch (e) {
      throw S5Error(switch (e.response?.statusCode) {
        401 || 403 => '登录状态已失效或没有权限，请重新登录。',
        409 when path == 'epay/dedicated' => '独享套餐已更新，请更新客户端后重新选择。',
        429 => '请求过于频繁，请稍后再试。',
        503 => '独享服务暂未开放，请稍后再试。',
        _ => '暂时无法确认服务状态，请先查看已有订单或联系客服。',
      });
    }
  }

  Future<List<S5Order>> orders() async {
    final j = await _request('addons', body: {});
    if (j['orders'] is! List) throw const S5Error('无法读取独享服务，请稍后重试。');
    return (j['orders'] as List)
        .whereType<Map>()
        .map(S5Order.fromJson)
        .toList();
  }

  Future<Map> create(
      {required String region,
      required int months,
      required int tier,
      required String note}) async {
    if (!regionPrices.containsKey(region) ||
        !s5Tiers.containsKey(tier) ||
        !s5Durations.contains(months)) {
      throw const S5Error('请选择地区、带宽和时长。');
    }
    final j = await _request('epay/dedicated', body: {
      'catalog': 's5-v2',
      'region': region,
      'months': months,
      'tier': tier,
      'note': note.trim()
    });
    if (j['id'] is! String ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(j['id']) ||
        j['claim'] is! String ||
        (j['claim'] as String).isEmpty ||
        j['amount'] == null) {
      throw const S5Error('订单信息不完整，请联系客服核对，避免重复下单。');
    }
    return j;
  }

  Future<String?> status(Map order) async {
    final j = await _request('epay/order/${Uri.encodeComponent(order['id'])}',
        claim: order['claim']);
    return j['state']?.toString();
  }
}

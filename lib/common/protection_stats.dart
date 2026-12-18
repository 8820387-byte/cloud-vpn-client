import 'dart:async';

import 'package:flutter/foundation.dart';

import 'preferences.dart';

String friendlyNetworkError(String error) {
  final s = error.toLowerCase();
  if (s.contains('timeout') || s.contains('timed out')) {
    return '连接超时，请检查网络或换一个入口。';
  }
  if (s.contains('dns') ||
      s.contains('no such host') ||
      s.contains('lookup ')) {
    return '域名解析失败，请检查 Wi-Fi 是否需要登录。';
  }
  if (s.contains('certificate') ||
      s.contains('x509') ||
      s.contains('fingerprint')) {
    return '服务器身份验证失败，请校准系统时间并刷新订阅。';
  }
  if (s.contains('permission') ||
      s.contains('denied') ||
      s.contains('access is denied')) {
    return 'VPN 权限不足，请检查系统授权。';
  }
  if (s.contains('address already in use') || s.contains('bind:')) {
    return '本地端口被占用，请关闭其他代理应用再试。';
  }
  if (s.contains('unreachable') || s.contains('network is down')) {
    return '网络暂时不可用，请检查 Wi-Fi 或移动数据。';
  }
  if (s.contains('refused') || s.contains('reset by peer')) {
    return '入口暂时不可用，请切换线路。';
  }
  return '连接出现问题，请重新连接或刷新订阅。';
}

class ProtectionStats {
  static const domains = {
    'doubleclick.net',
    'googleadservices.com',
    'googlesyndication.com',
    'google-analytics.com',
    'app-measurement.com',
    'adservice.google.com',
    'ads.twitter.com',
    'analytics.twitter.com',
    'adsystem.com',
    'amazon-adsystem.com',
    'scorecardresearch.com',
    'ads.yahoo.com',
    'ads.linkedin.com',
  };
  static const _enabled = 'cloud.blockAds.v1';
  static const _total = 'cloud.blocksToday.v1';
  static final enabled = ValueNotifier(false);
  static final today = ValueNotifier(0);
  static String _day = '';
  static Timer? _flush;
  static Future<void>? _loading;

  static bool rejected(String host, Iterable<String> chains) {
    if (!chains.contains('REJECT')) return false;
    final name = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    return domains.any((d) => name == d || name.endsWith('.$d'));
  }

  static String day(DateTime now) =>
      now.toLocal().toIso8601String().substring(0, 10);
  static void rollDay() {
    final current = day(DateTime.now());
    if (_day != current) {
      _day = current;
      today.value = 0;
    }
  }

  static Future<void> init() => _loading ??= _read();
  static Future<void> _read() async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    enabled.value = prefs?.getBool(_enabled) == true;
    _day = day(DateTime.now());
    final entry = prefs?.getString(_total)?.split('|');
    if (entry != null && entry.length == 2 && entry.first == _day) {
      today.value = int.tryParse(entry.last) ?? 0;
    }
  }

  static void observe(String host, Iterable<String> chains) {
    if (!enabled.value || !rejected(host, chains)) return;
    rollDay();
    today.value++;
    _flush ??= Timer(const Duration(seconds: 2), () async {
      _flush = null;
      try {
        final prefs = await preferences.sharedPreferencesCompleter.future;
        await prefs?.setString(_total, '$_day|${today.value}');
      } on Exception {
        // Counters may remain in memory. Never record domains or connection IDs.
      }
    });
  }

  static Future<void> setEnabled(bool value) async {
    await init();
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (await prefs?.setBool(_enabled, value) != true) {
      throw StateError('storage');
    }
    enabled.value = value;
  }

  static List<String> get rules => enabled.value
      ? [for (final host in domains) 'DOMAIN-SUFFIX,$host,REJECT']
      : const [];
}

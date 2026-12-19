import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'private_profile.dart';

class S5Issue implements Exception {
  final String message;
  const S5Issue(this.message);
  @override
  String toString() => message;
}

/// Never add the session to Profile, preferences, backup exports or API calls.
class PersonalS5 {
  static const pool = '自带 S5 · 自动加速';
  static const probe = 'https://www.gstatic.com/generate_204';
  static const selectors = ['Cloud', 'GLOBAL'];
  static const _hosts = {'api.lmtcloud.xyz', 'api2.lmtcloud.xyz'};
  static const _areas = {20453: '🇯🇵 日本', 20454: '🇺🇸 美国'};
  static final active = ValueNotifier<bool>(false);
  final String _ip, _user, _password, _binding;
  final int _port;
  final bool tls, udp;
  PersonalS5._(
    this._binding,
    this._ip,
    this._port,
    this._user,
    this._password,
    this.tls,
    this.udp,
  );

  static String _key(String id, String source) {
    final token = profileCredential(source);
    if (!privateProfileEnabled || id.isEmpty || token == null) {
      throw const S5Issue('请使用 Cloud 官方账号订阅。');
    }
    return sha256.convert(utf8.encode('$id\n$token')).toString();
  }

  static bool publicIp(String value) {
    final address = InternetAddress.tryParse(value);
    if (address == null ||
        address.type != InternetAddressType.IPv4 ||
        address.address != value) {
      return false;
    }
    final b = address.rawAddress;
    final a = b[0], c = b[1], d = b[2];
    return a != 0 &&
        a != 10 &&
        a != 127 &&
        a < 224 &&
        !(a == 100 && c >= 64 && c <= 127) &&
        !(a == 169 && c == 254) &&
        !(a == 172 && c >= 16 && c <= 31) &&
        !(a == 192 &&
            (c == 168 || c == 0 && (d == 0 || d == 2) || c == 88 && d == 99)) &&
        !(a == 198 && (c == 18 || c == 19 || c == 51 && d == 100)) &&
        !(a == 203 && c == 0 && d == 113);
  }

  factory PersonalS5.create({
    required String id,
    required String source,
    required String ip,
    required String port,
    required String user,
    required String password,
    required bool tls,
    required bool udp,
  }) {
    final host = ip.trim();
    final number = int.tryParse(port.trim());
    if (!publicIp(host)) throw const S5Issue('请填写 S5 服务商提供的公网 IPv4 地址。');
    if (number == null ||
        number < 1 ||
        number > 65535 ||
        !RegExp(r'^[0-9]{1,5}$').hasMatch(port.trim())) {
      throw const S5Issue('端口范围是 1 到 65535。');
    }
    if (user.isEmpty != password.isEmpty ||
        [user, password].any(
          (v) =>
              utf8.encode(v).length > 255 ||
              RegExp(r'[\x00-\x1f\x7f]').hasMatch(v),
        )) {
      throw const S5Issue('用户名和密码请同时填写或同时留空，每项最长 255 字节。');
    }
    return PersonalS5._(
      _key(id, source),
      host,
      number,
      user,
      password,
      tls,
      udp,
    );
  }

  bool belongs(String id, String url) {
    try {
      return _binding == _key(id, url);
    } catch (_) {
      return false;
    }
  }

  static void checkQuota({
    required int total,
    required int used,
    required int expires,
    required int nowSeconds,
  }) {
    if (expires != 0 && expires <= nowSeconds) {
      throw const S5Issue('当前套餐已到期，请先续费。');
    }
    if (total <= 0 || used < 0 || used >= total) {
      throw const S5Issue('没有可用套餐流量，请刷新订阅或补充流量。');
    }
  }

  // Only the authenticated AnyTLS edges already granted in this profile.
  List<Map<String, dynamic>> _edges(Map<String, dynamic> input) {
    final groups = input['proxy-groups'], nodes = input['proxies'];
    const unavailable = S5Issue('未找到套餐内的 Cloud 加速入口，请刷新官方订阅。');
    if (groups is! List || nodes is! List) throw unavailable;
    final all = <String, Map>{};
    for (final item in [...groups, ...nodes]) {
      if (item is! Map ||
          item['name'] is! String ||
          all.containsKey(item['name'])) {
        throw unavailable;
      }
      all[item['name'] as String] = item;
    }
    for (final name in selectors) {
      final group = all[name];
      if (group == null ||
          group['type'] != 'select' ||
          group['proxies'] is! List ||
          !(group['proxies'] as List).contains('🚀 自动选择')) {
        throw unavailable;
      }
    }
    final found = <String, Map<String, dynamic>>{};
    for (final p in nodes.whereType<Map>()) {
      final port = int.tryParse(p['port'].toString());
      final area = _areas[port];
      final host = p['server'], auth = p['password'];
      if (area == null ||
          !_hosts.contains(host) ||
          p['sni'] != host ||
          p['type'] != 'anytls' ||
          p['dialer-proxy'] != null ||
          (p['skip-cert-verify'] ?? false) != false ||
          auth is! String ||
          auth.isEmpty ||
          (udp && p['udp'] != true)) {
        continue;
      }
      final region = all[area];
      if (region == null ||
          region['type'] != 'fallback' ||
          region['hidden'] != true ||
          region['proxies'] is! List ||
          !(region['proxies'] as List).contains(p['name']) ||
          RegExp('独享|🔒|住宅|链式|聚合|Express').hasMatch(p['name'] as String)) {
        continue;
      }
      final key = '$host/$port';
      if (found.containsKey(key)) throw unavailable;
      final i = found.length + 1;
      found[key] = {
        'name': 'Cloud 入口 $i',
        'server': host,
        'sni': host,
        'port': port,
        'type': 'anytls',
        'password': auth,
        'udp': udp,
        'skip-cert-verify': false,
      };
    }
    if (found.isEmpty ||
        found.values.map((p) => p['password']).toSet().length != 1) {
      throw unavailable;
    }
    return found.values.toList();
  }

  // Every candidate goes through a paid dialer to the same SOCKS endpoint.
  Map<String, dynamic> build(Map<String, dynamic> input) {
    final edges = _edges(input);
    final routes = <Map<String, dynamic>>[
      for (var i = 1; i <= edges.length; i++)
        {
          'name': '自带 S5 · 路径 $i',
          'type': 'socks5',
          'server': _ip,
          'port': _port,
          if (_user.isNotEmpty) 'username': _user,
          if (_password.isNotEmpty) 'password': _password,
          'tls': tls,
          'skip-cert-verify': false,
          'udp': udp,
          'dialer-proxy': edges[i - 1]['name'],
        },
    ];
    final testNames = routes.map((p) => p['name'] as String).toList();
    final rules = input['rule'];
    return <String, dynamic>{
      for (final key in [
        'mixed-port',
        'port',
        'socks-port',
        'redir-port',
        'tproxy-port',
        'tun',
        'find-process-mode',
        'tcp-concurrent',
        'unified-delay',
        'keep-alive-interval',
        'authentication',
        'geodata-loader',
        'geox-url',
        'global-ua',
      ])
        if (input.containsKey(key)) key: input[key],
      'mode': 'rule',
      'allow-lan': false,
      'bind-address': '127.0.0.1',
      'external-controller': '',
      'external-ui': '',
      'log-level': 'silent',
      'ipv6': false,
      'profile': {'store-selected': false, 'store-fake-ip': false},
      'proxies': [...edges, ...routes],
      'proxy-groups': [
        for (final name in selectors)
          {
            'name': name,
            'type': 'select',
            'proxies': [pool],
            if (name == 'GLOBAL') 'hidden': true,
          },
        {
          'name': pool,
          'type': 'url-test',
          'hidden': true,
          'proxies': testNames,
          'url': probe,
          'interval': 300,
          'lazy': true,
          'expected-status': '204',
          'timeout': 6500,
          'tolerance': 80,
        },
      ],
      'dns': {
        'enable': true,
        'ipv6': false,
        'enhanced-mode': 'fake-ip',
        'default-nameserver': ['223.5.5.5', '1.12.12.12'],
        'proxy-server-nameserver': [
          'https://223.5.5.5/dns-query',
          'https://1.12.12.12/dns-query',
        ],
        'nameserver': [
          'https://1.1.1.1/dns-query#Cloud',
          'https://8.8.8.8/dns-query#Cloud',
        ],
      },
      'rule': [
        if (rules is List)
          for (final rule in rules.whereType<String>())
            if (RegExp(
              r'^(DOMAIN|DOMAIN-SUFFIX|DOMAIN-KEYWORD|IP-CIDR|IP-CIDR6),[^,]+,REJECT(-DROP)?(,no-resolve)?$',
            ).hasMatch(rule))
              rule,
        if (!udp) 'NETWORK,UDP,REJECT',
        'MATCH,Cloud',
      ],
    };
  }

  @override
  String toString() => 'PersonalS5(redacted)';
}

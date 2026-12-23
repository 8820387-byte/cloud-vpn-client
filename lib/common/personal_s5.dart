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
  static const alternateProbe = 'https://cp.cloudflare.com/generate_204';
  static const probeTimeout = Duration(seconds: 10);
  String testUrl = probe;
  static const selectors = ['Cloud', 'GLOBAL'];
  static const _hosts = {'api.lmtcloud.xyz', 'api2.lmtcloud.xyz'};
  static const _areas = {20453: '🇯🇵 日本', 20454: '🇺🇸 美国'};
  static final active = ValueNotifier<bool>(false);
  final String _host, _user, _password, _binding;
  String? _pinned;
  final int _port;
  bool? _tls;
  bool get detecting => _tls == null;
  bool get tls => _tls ?? true;
  final bool udp;
  PersonalS5._(
    this._binding,
    this._host,
    this._port,
    this._user,
    this._password,
    this._tls,
    this.udp,
  );

  static String _key(String id, String source) {
    final token = profileCredential(source);
    if (!privateProfileEnabled || id.isEmpty || token == null) {
      throw const S5Issue('请使用跃连 VPN 官方账号订阅。');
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

  static String _validateHost(String input) {
    final host = input.trim().toLowerCase();
    if (publicIp(host)) return host;
    final domain =
        host.endsWith('.') ? host.substring(0, host.length - 1) : host;
    final parts = domain.split('.');
    final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
    if (domain.length > 253 ||
        parts.length < 2 ||
        !parts.every(label.hasMatch) ||
        !RegExp(r'^(?:[a-z]{2,63}|xn--[a-z0-9-]+)$').hasMatch(parts.last) ||
        const {
          'local',
          'localhost',
          'internal',
          'lan',
          'home',
          'arpa',
          'onion',
          'invalid',
          'test',
          'example',
        }.contains(parts.last)) {
      throw const S5Issue('请填写公网 IPv4 或域名。端口单独填写，地址中请去掉协议、路径和账号。');
    }
    return domain;
  }

  // Only a numeric address goes to the upstream dialer. A reconfiguration or
  // change of ingress must not trigger a second lookup of the user's endpoint.
  Future<void> resolveEndpoint({
    Future<List<InternetAddress>> Function(String)? lookup,
  }) async {
    if (publicIp(_host) || _pinned != null) return;
    final List<InternetAddress> addresses;
    try {
      addresses = await (lookup != null
              ? lookup(_host)
              : InternetAddress.lookup(
                  _host,
                  type: InternetAddressType.IPv4,
                ))
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      throw const S5Issue('无法解析 S5 域名，请检查拼写和网络，或填写服务商提供的公网 IPv4。');
    }
    if (addresses.isEmpty || !addresses.every((a) => publicIp(a.address))) {
      throw const S5Issue('S5 域名必须只解析到公网 IPv4。请检查地址和本机 DNS。');
    }
    _pinned ??= addresses.first.address;
  }

  factory PersonalS5.create({
    required String id,
    required String source,
    required String ip,
    required String port,
    required String user,
    required String password,
    required bool? tls,
    required bool udp,
  }) {
    final host = _validateHost(ip);
    final number = _validateDetails(port, user, password);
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

  static int _validateDetails(String port, String user, String password) {
    final number = int.tryParse(port.trim());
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
    return number;
  }

  static S5Issue failure(Iterable<String?> issues, {required bool? tls}) {
    if (issues.contains('auth')) {
      return const S5Issue('代理拒绝了身份验证。请核对用户名、密码、会话是否过期，以及服务商的 IP 白名单。');
    }
    if (issues.contains('tls')) {
      return const S5Issue('TLS 握手或证书验证失败。请优先填写服务商的域名。普通 SOCKS5 请选择自动识别。');
    }
    if (issues.contains('protocol')) {
      return S5Issue(
        tls == false
            ? '未收到 SOCKS5 响应。请核对端口或改用自动识别。'
            : '未识别出 SOCKS5 服务。请核对代理协议和端口，HTTP 代理无法使用。',
      );
    }
    if (issues.contains('target')) {
      return const S5Issue('代理未能通过 HTTPS 检测。请检查服务商是否允许访问外部网站。');
    }
    if (issues.contains('dial')) {
      return const S5Issue('跃连 VPN 入口无法连到代理，请检查地址、端口、白名单和代理是否在线。');
    }
    if (issues.contains('timeout')) {
      return const S5Issue('代理响应超时。请检查网络、端口或稍后重试。');
    }
    return const S5Issue('未能确认可用的 SOCKS5 连接。请检查代理地址、端口和协议。');
  }

  Future<void> finishDetection(
    List<String?> results,
    Future<bool> Function() approvePlain,
  ) async {
    if (!detecting) throw const S5Issue('连接方式已改变，请重新检测。');
    if (results.contains('secure')) {
      _tls = true;
    } else if (results.contains('plain') && !results.contains('tls')) {
      if (!await approvePlain()) {
        throw const S5Issue('已取消普通 SOCKS5 连接，没有向代理发送账号和密码。');
      }
      _tls = false;
    } else {
      throw failure(results, tls: null);
    }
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
    const unavailable = S5Issue('未找到套餐内的跃连 VPN 加速入口，请刷新官方订阅。');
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
    final address = _pinned ?? _host;
    if (!publicIp(address)) throw const S5Issue('尚未验证 S5 域名，请重新检测。');
    final edges = _edges(input);
    final routes = <Map<String, dynamic>>[
      for (var i = 1; i <= edges.length; i++)
        {
          'name': '自带 S5 · 路径 $i',
          'type': 'socks5',
          'server': address,
          'cloud-personal': true,
          if (detecting) 'cloud-detect': true,
          if (tls && _pinned != null) 'cloud-server-name': _host,
          'port': _port,
          if (!detecting && _user.isNotEmpty) 'username': _user,
          if (!detecting && _password.isNotEmpty) 'password': _password,
          'tls': tls,
          'skip-cert-verify': false,
          'udp': udp && !detecting,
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
          'url': testUrl,
          'interval': 300,
          'lazy': true,
          'expected-status': '204',
          'timeout': probeTimeout.inMilliseconds,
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

class S5Import {
  final String host, port, user, password;
  final bool? tls;
  const S5Import._(this.host, this.port, this.user, this.password, this.tls);
  static const invalid = S5Issue(
    '未识别到单条 SOCKS5 信息。支持地址:端口:用户名:密码或 socks5:// 链接。',
  );

  static S5Import parse(String input) {
    try {
      var s = input.trim();
      if (s.isEmpty || s.length > 2400 || s.contains(RegExp(r'[\r\n\x00]'))) {
        throw invalid;
      }
      bool? tls;
      final scheme = RegExp(r'^([A-Za-z][A-Za-z0-9+.-]*)://').firstMatch(s);
      if (scheme != null) {
        tls = switch (scheme[1]!.toLowerCase()) {
          'socks5' || 'socks5h' || 'socks' => false,
          'socks5s' || 'socks5+tls' => true,
          _ => throw invalid,
        };
        s = s.substring(scheme.end);
        if (s.endsWith('/')) s = s.substring(0, s.length - 1);
        if (s.contains(RegExp(r'[/?#\s]'))) throw invalid;
      }
      S5Import parts(
        String host,
        String port, [
        String user = '',
        String pass = '',
      ]) {
        final address = PersonalS5._validateHost(host);
        if (scheme != null) {
          user = Uri.decodeComponent(user);
          pass = Uri.decodeComponent(pass);
        }
        final number = PersonalS5._validateDetails(port, user, pass);
        return S5Import._(address, '$number', user, pass, tls);
      }

      final pair = RegExp(r'^([^:@\s]+):([0-9]{1,5})$');
      final at = s.lastIndexOf('@');
      if (at > 0) {
        final dest = pair.firstMatch(s.substring(at + 1));
        final auth = s.substring(0, at);
        final split = auth.indexOf(':');
        if (dest != null && split > 0 && !auth.contains('@') &&
            (scheme != null || split == auth.lastIndexOf(':'))) {
          return parts(
            dest[1]!,
            dest[2]!,
            auth.substring(0, split),
            auth.substring(split + 1),
          );
        }
      }
      final basic = pair.firstMatch(s);
      if (basic != null) return parts(basic[1]!, basic[2]!);
      final row = RegExp(
        r'^([^:@\s]+):([0-9]{1,5})[:@]([^:\s]+):(.+)$',
      ).firstMatch(s);
      if (row != null) return parts(row[1]!, row[2]!, row[3]!, row[4]!);
      if (scheme == null) {
        final words = s.split(RegExp(r'\s+'));
        if (words.length == 4) {
          return parts(words[0], words[1], words[2], words[3]);
        }
        final back = RegExp(
          r'^([^:@\s]+):([^:@\s]+):([^:@\s]+):([0-9]{1,5})$',
        ).firstMatch(s);
        if (back != null) return parts(back[3]!, back[4]!, back[1]!, back[2]!);
      }
      throw invalid;
    } on S5Issue {
      rethrow;
    } catch (_) {
      throw invalid;
    }
  }

  @override
  String toString() => 'S5Import(redacted)';
}

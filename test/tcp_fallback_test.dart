import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/common/tcp_fallback.dart';

void main() {
  Map<String, dynamic> fixture() => {
        'proxies': [
          {'name': 'quic', 'type': 'hysteria2'},
          {'name': 'ws', 'type': 'vless', 'tls': true, 'network': 'ws'},
          {
            'name': 'bad',
            'type': 'vless',
            'tls': true,
            'skip-cert-verify': true
          },
          {'name': 'other', 'type': 'anytls'},
          {'name': 'chain', 'type': 'trojan', 'dialer-proxy': 'hop'},
        ],
        'proxy-groups': [
          for (final name in ['Cloud', 'GLOBAL'])
            {
              'name': name,
              'type': 'select',
              'proxies': [TcpFallback.auto]
            },
          {
            'name': TcpFallback.auto,
            'type': 'fallback',
            'proxies': ['quic', 'ws', 'bad', 'chain']
          },
        ],
      };
  test('eligible TCP is scoped to auto membership', () {
    final cfg = fixture();
    expect(TcpFallback.apply(cfg), true);
    expect(cfg['proxy-groups'][2]['proxies'], ['ws']);
    expect(cfg['proxies'].length, 5);
  });
  test('shared residential nodes do not block emergency TCP mode', () {
    final cfg = fixture();
    cfg['proxies'].add({'name': '🇹🇼 台湾 · 台北 住宅 01', 'type': 'hysteria2'});
    cfg['proxy-groups'].add({
      'name': '🏡 共享住宅',
      'type': 'fallback',
      'proxies': ['🇹🇼 台湾 · 台北 住宅 01'],
    });
    expect(TcpFallback.apply(cfg), true);
    expect(cfg['proxy-groups'][2]['proxies'], ['ws']);
  });
  test('dedicated, unverifiable and incompatible subscriptions stay intact',
      () {
    for (final fail in ['exclusive', 'noTLS', 'stale', 'noGlobal']) {
      final cfg = fixture();
      if (fail == 'exclusive') {
        cfg['proxies'].add({'name': '🔒 我的独享', 'type': 'socks5'});
      }
      if (fail == 'noTLS') cfg['proxies'][1]['tls'] = false;
      if (fail == 'stale') cfg['proxy-groups'][2]['use'] = ['untested'];
      if (fail == 'noGlobal') cfg['proxy-groups'].removeAt(1);
      final before = cfg.toString();
      expect(TcpFallback.apply(cfg), false);
      expect(cfg.toString(), before);
    }
  });
}

import 'dart:convert';
import 'package:fl_clash/common/tcp_fallback.dart';
import 'package:fl_clash/common/verified_routes.dart';
import 'package:flutter_test/flutter_test.dart';

const auto = TcpFallback.auto;
final source = "https://cloud.ihezu.me/s/${'a' * 20}";
final pin = 'b' * 64;
final now = DateTime.fromMillisecondsSinceEpoch(500000);

Map<String, dynamic> fixture() => {
      'proxies': <Map<String, dynamic>>[
        {
          'name': 'h',
          'type': 'hysteria2',
          'ports': '31000-31999',
          'server': 'h.invalid',
          'sni': 'cert.invalid',
          'skip-cert-verify': true
        },
        {'name': 'a', 'type': 'anytls'},
        {
          'name': 'r',
          'type': 'vless',
          'network': 'tcp',
          'tls': true,
          'reality-opts': {}
        },
        {'name': 'x', 'type': 'vless', 'network': 'xhttp', 'tls': true},
        {
          'name': 'late',
          'type': 'hysteria2',
          'server': 'old.invalid',
          'sni': 'cert.invalid',
          'ports': '2000-2999',
          'skip-cert-verify': true
        },
        {'name': 'ws', 'type': 'vless', 'network': 'ws', 'tls': true},
      ],
      'proxy-groups': <Map<String, dynamic>>[
        {
          'name': auto,
          'type': 'fallback',
          'hidden': true,
          'proxies': ['h', 'a', 'r', 'x', 'pool', 'ws']
        },
        {
          'name': 'pool',
          'type': 'load-balance',
          'hidden': true,
          'proxies': ['late', 'ws']
        },
        for (final name in ['GLOBAL', 'Cloud'])
          {
            'name': name,
            'type': 'select',
            'proxies': [auto, 'pool', 'ws']
          },
      ]
    };

void main() {
  final key = VerifiedRoutes.identity(fixture()['proxies'][0])!;
  final lateKey = VerifiedRoutes.identity(fixture()['proxies'][4])!;
  final known = {key: (pin, 100, 800), lateKey: (pin, 100, 800)};
  bool apply(Map<String, dynamic> c) =>
      VerifiedRoutes.apply(c, source, pins: known, now: now);
  test(
      'only authenticated bindings are added and nested groups keep original order',
      () {
    final doc = fixture();
    final groups = doc['proxy-groups'] as List;
    final before = jsonEncode(groups.sublist(1));
    expect(apply(doc), isTrue);
    expect(groups[0]['prefer-verified'], 4);
    expect(groups[0]['proxies'], ['h', 'a', 'r', 'x', 'pool', 'ws']);
    expect(jsonEncode(groups.sublist(1)), before);
    for (final i in [0, 4]) {
      expect(doc['proxies'][i]['fingerprint'], pin);
      expect(doc['proxies'][i]['skip-cert-verify'], isFalse);
    }
  });
  test('missing, premature, expired or malformed pins cannot authorize a route',
      () {
    for (final value in [(pin, 0, 500), (pin, 600, 900), ('bad', 0, 900)]) {
      final doc = fixture();
      expect(VerifiedRoutes.apply(doc, source, pins: {key: value}, now: now),
          isTrue);
      expect(doc['proxy-groups'][0]['proxies'], ['a', 'r', 'x', 'ws']);
      expect(doc['proxy-groups'][0]['prefer-verified'], 3);
      expect(doc['proxy-groups'][1]['proxies'], ['late', 'ws']);
    }
  });
  test('unknown endpoints and conflicting leafs cannot silently inherit trust',
      () {
    for (final field in ['server', 'ports', 'sni', 'fingerprint']) {
      final doc = fixture();
      doc['proxies'][0][field] = 'other.invalid';
      expect(apply(doc), isTrue);
      expect(doc['proxy-groups'][0]['proxies'], isNot(contains('h')));
    }
  });
  test(
      'third party, explicit chains, dedicated and unrelated layouts are preserved',
      () {
    for (final kind in [
      'external',
      'chain',
      'dedicated',
      'legacy',
      'provider',
      'visible'
    ]) {
      final doc = fixture();
      final group = doc['proxy-groups'][0];
      if (kind == 'chain') doc['proxies'][0]['dialer-proxy'] = 'hop';
      if (kind == 'dedicated') {
        doc['proxies'][0]['name'] = '我的独享';
        group['proxies'][0] = '我的独享';
      }
      if (kind == 'provider') group['use'] = ['provider'];
      if (kind == 'visible') group['hidden'] = false;
      if (kind == 'legacy') group['proxies'].removeAt(2);
      final original = jsonEncode(doc);
      expect(
          VerifiedRoutes.apply(
              doc, kind == 'external' ? 'https://external.invalid' : source,
              pins: known, now: now),
          isFalse);
      expect(jsonEncode(doc), original);
    }
  });
  test(
      'a cycle, unknown group or unverified nested member cannot re-enter auto',
      () {
    for (final member in ['pool', auto, 'not-listed', 'DIRECT']) {
      final doc = fixture();
      doc['proxy-groups'][1]['proxies'].add(member);
      expect(apply(doc), isTrue);
      expect(doc['proxy-groups'][0]['proxies'], isNot(contains('pool')));
    }
  });
  test('emergency TCP keeps only its eligible routes and the three priorities',
      () {
    final doc = fixture();
    expect(apply(doc), isTrue);
    expect(TcpFallback.apply(doc), isTrue);
    expect(doc['proxy-groups'][0]['proxies'], ['a', 'r', 'x', 'ws']);
    expect(doc['proxy-groups'][0]['prefer-verified'], 3);
  });
  test('standard certificate verification is never replaced with a local pin',
      () {
    final doc = fixture();
    doc['proxies'][0]['skip-cert-verify'] = false;
    expect(apply(doc), isTrue);
    expect(doc['proxies'][0].containsKey('fingerprint'), isFalse);
  });
}

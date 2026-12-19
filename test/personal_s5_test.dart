import 'dart:convert';
import 'dart:math';
import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/xboard/features/s5/personal_s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String ephemeral() => List.generate(
    25, (_) => String.fromCharCode(65 + Random.secure().nextInt(26))).join();
final url = 'https://cloud.ihezu.me/s/${ephemeral()}';
PersonalS5 session(
        {String ip = '8.8.8.8',
        String port = '1080',
        String user = '',
        String password = '',
        bool udp = false,
        String? source}) =>
    PersonalS5.create(
        id: 'profile',
        source: source ?? url,
        ip: ip,
        port: port,
        user: user,
        password: password,
        tls: true,
        udp: udp);

Map<String, dynamic> baseline() {
  final auth = ephemeral();
  final edges = <Map<String, dynamic>>[];
  final groups = <Map<String, dynamic>>[
    for (final key in PersonalS5.selectors)
      {
        'name': key,
        'type': 'select',
        'proxies': ['🚀 自动选择']
      },
  ];
  for (final port in [20453, 20454]) {
    final names = <String>[];
    for (final h in ['api.lmtcloud.xyz', 'api2.lmtcloud.xyz']) {
      names.add('$h/$port');
      edges.add({
        'type': 'anytls',
        'server': h,
        'port': port,
        'sni': h,
        'password': auth,
        'name': names.last,
        'udp': true
      });
    }
    groups.add({
      'type': 'fallback',
      'name': port == 20453 ? '🇯🇵 日本' : '🇺🇸 美国',
      'hidden': true,
      'proxies': names
    });
  }
  return {
    'proxies': edges,
    'proxy-groups': groups,
    'rule': ['DOMAIN,blocked,REJECT', 'MATCH,DIRECT'],
    'proxy-providers': {'extra': {}},
    'allow-lan': true,
    'external-controller': 'test'
  };
}

void main() {
  test('only authorized official profiles and same owner', () {
    final item = session();
    expect(item.belongs('profile', url), isTrue);
    expect(item.belongs('another', url), isFalse);
    expect(item.belongs('profile', '${url}a'), isFalse);
    expect(
        () => session(source: 'https://example.org/'), throwsA(isA<S5Issue>()));
  });
  test('reject local, ambiguous and reserved destinations', () {
    for (final ip in [
      '0.0.0.0',
      '127.0.0.1',
      '127.1',
      '010.1.2.3',
      '10.0.0.2',
      '192.168.0.1',
      '172.16.0.1',
      '169.254.169.254',
      '100.64.0.1',
      'localhost',
      '::1',
      '198.18.0.9',
      '224.0.0.3',
      '255.255.255.255',
      '8.8.8.8\nany'
    ]) {
      expect(() => session(ip: ip), throwsA(isA<S5Issue>()), reason: ip);
    }
    for (final port in ['0', '65536', '1a', '-1']) {
      expect(() => session(port: port), throwsA(isA<S5Issue>()));
    }
  });
  test('invalid authentication is not logged', () {
    expect(() => session(user: ephemeral()), throwsA(isA<S5Issue>()));
    expect(() => session(password: ephemeral()), throwsA(isA<S5Issue>()));
    expect(() => session(password: '测' * 90, user: ephemeral()),
        throwsA(isA<S5Issue>()));
    final secret = ephemeral();
    expect(
        session(user: ephemeral(), password: secret)
            .toString()
            .contains(secret),
        isFalse);
  });
  test('exhausted or expired plan cannot start', () {
    void check(int total, int used, int expires) => PersonalS5.checkQuota(
        total: total, used: used, expires: expires, nowSeconds: 100);
    check(10, 9, 0);
    check(20, 0, 101);
    for (final row in [
      [0, 0, 0],
      [10, 10, 0],
      [10, 11, 0],
      [10, 0, 100],
      [10, 0, 10]
    ]) {
      expect(() => check(row[0], row[1], row[2]), throwsA(isA<S5Issue>()));
    }
  });
  test(
      'four metered paths share exactly one SOCKS exit and never alter the profile',
      () {
    final base = baseline(), original = jsonEncode(base), secret = ephemeral();
    final out = session(user: ephemeral(), password: secret).build(base);
    expect(jsonEncode(base) == original, isTrue);
    expect(original.contains(secret), isFalse);
    final routes =
        (out['proxies'] as List).where((p) => p['type'] == 'socks5').toList();
    expect(routes, hasLength(4));
    expect(routes.map((p) => p['dialer-proxy']).toSet(), hasLength(4));
    expect(
        routes.every((p) =>
            p['server'] == '8.8.8.8' &&
            p['password'] == secret &&
            p['tls'] == true &&
            p['skip-cert-verify'] == false),
        isTrue);
    expect(out['allow-lan'], false);
    expect(out['external-controller'], '');
    expect(out.containsKey('proxy-providers'), isFalse);
    expect(out['rule'],
        ['DOMAIN,blocked,REJECT', 'NETWORK,UDP,REJECT', 'MATCH,Cloud']);
    for (final g in (out['proxy-groups'] as List).take(2)) {
      expect(g['proxies'], [PersonalS5.pool]);
    }
    expect(out['proxy-groups'][2]['proxies'],
        routes.map((p) => p['name']).toList());
  });
  test('a plan cannot inherit another account or a private or insecure node',
      () {
    for (final x in [
      {'server': 'example.com'},
      {'skip-cert-verify': true},
      {'type': 'socks5'},
      {'port': 20571},
      {'dialer-proxy': 'DIRECT'},
      {'udp': false}
    ]) {
      final b = baseline();
      for (final p in b['proxies']) {
        p.addAll(x);
      }
      expect(() => session(udp: true).build(b), throwsA(isA<S5Issue>()));
    }
    final b = baseline();
    b['proxies'][0]['password'] = ephemeral();
    expect(() => session().build(b), throwsA(isA<S5Issue>()));
  });
  test(
      'UDP explicit, no direct or alternative exit even if only one ingress exists',
      () {
    final b = baseline();
    b['proxies'].removeRange(1, 4);
    final out = session(udp: true).build(b);
    expect(out['proxies'], hasLength(2));
    expect(out['proxies'][1]['udp'], isTrue);
    expect(out['proxies'][1].containsKey('username'), isFalse);
    expect(out['rule'], ['DOMAIN,blocked,REJECT', 'MATCH,Cloud']);
  });
  testWidgets('explicit consent, small screen, masked input and disconnect',
      (tester) async {
    tester.view.physicalSize = const Size(340, 730);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => PersonalS5.active.value = false);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: PersonalS5Form(
            remaining: '12 GB',
            start: (ip, port, user, pw, tls, udp, approvePlain) async {
              calls++;
              PersonalS5.active.value = true;
            },
            stop: () async {
              PersonalS5.active.value = false;
            })));
    expect(
        tester.widgetList<TextField>(find.byType(TextField)).last.obscureText,
        true);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('检测并加速'));
    await tester.tap(find.text('检测并加速'));
    await tester.pump();
    expect(calls, 0);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检测并加速'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.text('断开并清除'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });
}

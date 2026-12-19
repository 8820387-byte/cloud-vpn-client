import 'dart:io';

import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/xboard/features/s5/personal_s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'personal_s5_test.dart' as fixture;

const domain = 'edge.example.org';
const name = 'mock-session-A';
const dummy = 'synthetic';
PersonalS5 autoSession() => PersonalS5.create(
    id: 'profile',
    source: fixture.url,
    ip: ' Edge.EXAMPLE.org. ',
    port: '35001',
    user: name,
    password: dummy,
    tls: null,
    udp: true);
Future<List<InternetAddress>> lookup(String host) async {
  expect(host, domain);
  return [InternetAddress('1.1.1.1'), InternetAddress('8.8.8.8')];
}

void main() {
  test('parse one proxy, preserving mixed case credentials and protocols', () {
    for (final row in [
      '$domain:35001:$name:$dummy',
      '$domain:35001@$name:$dummy',
      '$name:$dummy@$domain:35001',
      '$name:$dummy:$domain:35001',
      '$domain 35001 $name $dummy',
      'socks5://$name:$dummy@$domain:35001/',
      'socks5h://$name:$dummy@$domain:35001',
      'socks5+tls://$name:$dummy@$domain:35001',
    ]) {
      final result = S5Import.parse(row);
      expect([result.host, result.port, result.user, result.password],
          [domain, '35001', name, dummy]);
      expect(result.tls, row.contains('://') ? row.contains('+tls') : null);
      expect(result.toString(), isNot(contains(dummy)));
    }
    expect(S5Import.parse('8.8.8.8:9004').port, '9004');
    expect(
        S5Import.parse('socks5s://a:p%3A%40%2B@$domain:443').password, 'p:@+');
    expect(S5Import.parse('$domain:1080:b:s:e@cret').password, 's:e@cret');
    expect(S5Import.parse('$domain:1080:b:s@other.example.org:123').host,domain);
  });
  test('refuse malformed imports without including credentials in errors', () {
    for (final raw in [
      'http://$name:$dummy@$domain:1080',
      'socks5://$name:%zz@$domain:1080',
      '$domain:1080\n$domain:1081',
      '127.0.0.1:1080:$name:$dummy',
      'foo.local:1080',
      '0x7f.0.0.1:1080',
      'a..example.com:1',
      'bad-.example.com:1',
      'socks5://$domain:1080/?arg=$dummy',
      '$domain:99999',
      '$domain:0',
      '',
    ]) {
      expect(
          () => S5Import.parse(raw),
          throwsA(isA<S5Issue>()
              .having((e) => e.message, 'message', isNot(contains(dummy)))));
    }
  });
  test('do not fall through to remote DNS or permit mixed answers', () async {
    final item = autoSession();
    for (final bad in [
      '10.0.0.1',
      '127.0.0.1',
      '169.254.169.254',
      '198.18.0.1',
      '::1'
    ]) {
      await expectLater(
          item.resolveEndpoint(
              lookup: (_) async =>
                  [InternetAddress('8.8.8.8'), InternetAddress(bad)]),
          throwsA(isA<S5Issue>()));
    }
    await expectLater(
        item.resolveEndpoint(lookup: (_) async => []), throwsA(isA<S5Issue>()));
    await expectLater(
        item.resolveEndpoint(lookup: (_) async => throw Exception(dummy)),
        throwsA(isA<S5Issue>()));
    expect(() => item.build(fixture.baseline()), throwsA(isA<S5Issue>()));
  });
  test('no authentication during detection, pin resolved IP once, keep SNI',
      () async {
    final item = autoSession();
    await item.resolveEndpoint(lookup: lookup);
    await item.resolveEndpoint(
        lookup: (_) async => throw StateError('second lookup'));
    final before = item.build(fixture.baseline())['proxies'] as List;
    expect(
        before.skip(4).every((p) =>
            p['server'] == '1.1.1.1' &&
            p['cloud-detect'] == true &&
            p['cloud-server-name'] == domain &&
            p['tls'] == true &&
            p['udp'] == false &&
            p['password'] == null &&
            p['username'] == null),
        true);
    await item.finishDetection(['secure', 'plain'],
        () async => throw StateError('unexpected downgrade'));
    final after = item.build(fixture.baseline())['proxies'] as List;
    expect(
        after.skip(4).every((p) =>
            p['server'] == '1.1.1.1' &&
            p['cloud-detect'] == null &&
            p['cloud-server-name'] == domain &&
            p['tls'] == true &&
            p['skip-cert-verify'] == false &&
            p['password'] == dummy &&
            p['udp'] == true),
        true);
  });
  test('plain always requires confirmation, invalid TLS cannot fall back',
      () async {
    final item = autoSession();
    await item.resolveEndpoint(lookup: lookup);
    var asked = false;
    await expectLater(
        item.finishDetection(['tls', 'plain'], () async => asked = true),
        throwsA(isA<S5Issue>()));
    expect(asked, false);
    await expectLater(item.finishDetection(['plain'], () async => false),
        throwsA(isA<S5Issue>()));
    expect(item.detecting, true);
    expect(item.build(fixture.baseline()).toString(), isNot(contains(dummy)));
    await item.finishDetection(['plain', 'dial'], () async => asked = true);
    expect(asked, true);
    final rows = item.build(fixture.baseline())['proxies'] as List;
    expect(
        rows.skip(4).every((p) =>
            p['password'] == dummy &&
            p['tls'] == false &&
            p['cloud-server-name'] == null &&
            p['cloud-detect'] == null),
        true);
  });
  test('distinguish common failure reasons without passing engine text', () {
    final codes = [
      'tls',
      'auth',
      'protocol',
      'timeout',
      'dial',
      'target',
      dummy
    ];
    final errors =
        codes.map((c) => PersonalS5.failure([c], tls: null).message).toSet();
    expect(errors, hasLength(codes.length));
    expect(errors.join(), isNot(contains(dummy)));
  });
  testWidgets(
      'import on tap and approve ordinary SOCKS5 inline on a small screen',
      (tester) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0, starts = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': '$domain:35001:$name:$dummy'};
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        home: PersonalS5Form(
      remaining: '10 GB',
      start: (ip, port, user, password, tls, udp, approve) async {
        expect([ip, port, user, password, tls, udp],
            [domain, '35001', name, dummy, null, false]);
        if (await approve()) starts++;
      },
      stop: () async {},
    )));
    expect(reads, 0);
    await tester.tap(find.text('一键导入'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.text(domain), findsOneWidget);
    expect(
        tester.widgetList<TextField>(find.byType(TextField)).last.obscureText,
        true);
    await tester.drag(find.byType(ListView), const Offset(0, -620));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, false);
    expect(find.textContaining('明文'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检测并加速'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('确认连接'), findsNothing);
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(tester.takeException(), isNull);
  });
}

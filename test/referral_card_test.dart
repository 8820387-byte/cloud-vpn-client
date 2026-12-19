import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/xboard/features/invite/referral_card.dart';

void main() {
  final body = {
    'stat': [7, 1845, 203, 10, 601],
    'codes': [
      {'status': true, 'code': 'old-test'},
      {'status': false, 'code': 'demo-test'}
    ]
  };
  test('only a usable, first-party invitation is offered', () {
    final info = ReferralSummary.parse(body);
    expect(info.link, 'https://cloud.ihezu.me/#/register?code=demo-test');
    for (final entry in [
      {'code': 'bad&link', 'status': false},
      {'code': 'disabled', 'status': 1},
      {'code': 'missing'},
      {'code': 'https://example.org', 'status': 0},
    ]) {
      expect(
          ReferralSummary.parse({
            ...body,
            'codes': [entry]
          }).link,
          isNull);
    }
    expect(
        ReferralSummary.parse({
          ...body,
          'codes': [
            {'status': 0, 'code': 'testDemo'}
          ]
        }).link,
        isNotNull);
  });
  test('missing or invalid financial amounts fail closed', () {
    for (final amounts in [
      [],
      [0, 0, 0, 10],
      [0, 0, 0, 101, 1],
      [1, -1, 0, 10, 0],
      [1, 0, 1, 10, 'wrong']
    ]) {
      expect(() => ReferralSummary.parse({...body, 'stat': amounts}),
          throwsFormatException);
    }
  });
  testWidgets(
      'compact referral view separates cents and people and copies only on demand',
      (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? copied;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: ReferralDetails(
                        summary: ReferralSummary.parse(body),
                        onCreate: () => fail('unexpected generation'),
                        onCopy: (v) => copied = v,
                        onManage: () {}))))));
    for (final label in ['7 人', '¥18.45', '¥2.03', '¥6.01', '复制邀请链接']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('10%'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(copied, isNull);
    await tester.ensureVisible(find.text('复制邀请链接'));
    await tester.tap(find.text('复制邀请链接'));
    expect(copied, endsWith('code=demo-test'));
  });
}

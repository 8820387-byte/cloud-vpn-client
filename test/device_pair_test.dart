import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/xboard/features/sessions/pair_api.dart';
import 'package:fl_clash/xboard/features/sessions/pair_page.dart';
import 'package:qr_flutter/qr_flutter.dart';

class FakePair extends PairApi {
  int approvals = 0, cancellations = 0;
  @override
  Future<Map<String, dynamic>> send(
      String action, Map<String, String> data) async {
    if (action == 'start') return {'id': 'x' * 43};
    if (action == 'poll') return {'state': 'claimed', 'digits': '023456'};
    if (action == 'approve' && data['digits'] == '023456') {
      approvals++;
      return {'state': 'approved'};
    }
    throw const PairFailure();
  }

  @override
  Future<void> cancel(String id) async {
    cancellations++;
  }
}

void main() {
  test('only accepts short-lived pairing format from Cloud', () {
    final code = 'x' * 43;
    expect(scanPairCode('$pairPrefix$code') == code, isTrue);
    for (final data in [
      null,
      code,
      'https://cloud.ihezu.me/',
      '$pairPrefix$code#',
      '$pairPrefix$code?',
      '$pairPrefix$code\n',
      '$pairPrefix${code.substring(1)}'
    ]) {
      expect(() => scanPairCode(data), throwsA(isA<PairFailure>()));
    }
    for (final data in ['00000', '00000a', '0000000', '0 0000', 0, null]) {
      expect(() => pairDigits(data), throwsA(isA<PairFailure>()));
    }
    expect(pairDigits('000123'), '000123');
    expect(officialPanel('https://cloud.ihezu.me/api/v1'), isTrue);
    for (final url in [
      'http://cloud.ihezu.me',
      'https://cloud.ihezu.me.example.invalid',
      'https://bad@cloud.ihezu.me',
      'https://cloud.ihezu.me:8443',
      null
    ]) {
      expect(officialPanel(url), isFalse);
    }
  });
  testWidgets('phone claim hides QR but requires a separate desktop approval',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 540);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final api = FakePair();
    await tester.pumpWidget(MaterialApp(home: DevicePairPage(api: api)));
    await tester.pump();
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('023 456'), findsOneWidget);
    expect(api.approvals, 0);
    await tester.tap(find.text('数字一致，允许登录'));
    await tester.pumpAndSettle();
    expect(api.approvals, 1);
    expect(api.cancellations, 0);
    expect(find.textContaining('已确认'), findsOneWidget);
  });
  testWidgets('closing without approval cancels the request', (tester) async {
    final api = FakePair();
    await tester.pumpWidget(MaterialApp(home: DevicePairPage(api: api)));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(api.cancellations, 1);
    expect(api.approvals, 0);
  });
}

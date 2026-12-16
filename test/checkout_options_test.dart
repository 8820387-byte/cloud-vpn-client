import 'package:fl_clash/xboard/features/payment/models/checkout_options.dart';
import 'package:fl_clash/xboard/features/payment/widgets/checkout_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  test('Cloud trial is a period plan with the original checkout key', () {
    final trial = planOptions('体验卡', {'onetime_price': 6}).single;
    expect(trial.category, PlanCategory.period);
    expect(trial.period, 'onetime_price');
    expect(trial.label, '7 天体验');
  });

  test('recurring plans and non-expiring traffic use distinct filters', () {
    final result = planOptions('套餐', {
      'onetime_price': 20,
      'month_price': 12,
      'quarter_price': 30,
      'year_price': 0,
      'half_year_price': null,
      'two_year_price': -1,
    });
    expect(result.map((e) => e.category), [
      PlanCategory.period,
      PlanCategory.period,
      PlanCategory.traffic,
    ]);
    expect(result.last.price, 20);
    expect(orderYuan(2000), result.last.price);
    expect(orderYuan(205), 2.05);
    expect(checkoutPeriod('onetime'), 'onetime_price');
    expect(checkoutPeriod('month_price'), 'month_price');
    expect(checkoutPeriod('monthly'), 'month_price');
    expect(formatSpeed(null), '不限速');
    expect(formatSpeed(0), '不限速');
    expect(formatSpeed(50), '50 Mbps');
  });

  test('only the exact Cloud HTTPS gateway can be sent to resolve', () {
    expect(isCloudGateway('https://pay.ihezu.me/submit.php'), isTrue);
    for (final link in [
      'https://pay.ihezu.me.other.invalid/login',
      'https://pay.ihezu.me@other.invalid/',
      'https://user@pay.ihezu.me/',
      'https://pay.ihezu.me:4443/',
      'http://pay.ihezu.me/',
      'javascript:alert(1)',
      'https://pay.ihezu.me\\@elsewhere.invalid',
    ]) {
      expect(isCloudGateway(link), isFalse);
    }
  });

  test('checkout handles balance settlement, QR text and gateway URLs', () {
    expect(checkoutPayload({'type': -1, 'data': true}), isEmpty);
    expect(checkoutPayload({'type': -1, 'data': false}), isNull);
    expect(
        checkoutPayload({'type': 0, 'data': 'weixin://test'}), 'weixin://test');
    expect(checkoutPayload({'type': 1, 'data': 'https://example.invalid/'}),
        'https://example.invalid/');
    expect(checkoutPayload({'type': 1, 'data': 'javascript:void(0)'}), isNull);
    expect(checkoutPayload({'type': 0, 'data': '<html>error</html>'}), isNull);
    expect(checkoutPayload({'type': 7, 'data': 'unrecognized'}), isNull);
    expect(isTradeNo('ABC-123'), isTrue);
    expect(isTradeNo('123&foo=bar'), isFalse);
    expect(isFinalOrder(1), isFalse);
    expect(isFinalOrder(2), isTrue);
    expect(isFinalOrder(3), isTrue);
  });

  testWidgets('local cashier renders a code and explicit copy action',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
          body: CheckoutCode(
        qrText: 'weixin://test',
        payUrl: 'https://example.invalid/checkout',
      )),
    ));
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('复制支付链接'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: CheckoutCode(payUrl: 'javascript:void(0)')),
    ));
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('复制支付链接'), findsNothing);
  });
}

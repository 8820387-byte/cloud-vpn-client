import 'package:fl_clash/xboard/features/payment/models/checkout_api.dart';
import 'package:fl_clash/xboard/features/payment/models/checkout_options.dart';
import 'package:fl_clash/xboard/features/payment/pages/plan_purchase_page.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_sheet.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _trade = '2026122400000000000000001';
const _plan = PlanData(
    id: 7,
    groupId: 1,
    transferEnable: 150,
    name: '月卡',
    show: true,
    monthPrice: 20);

class _Api extends CheckoutApi {
  _Api({this.cents = 2000, this.open = const [], this.created = true});
  final double cents;
  final List<OrderData> open;
  final bool created;
  final creates = <String>[], pays = <String>[], cancels = <String>[];

  OrderData get _order => OrderData(
      planId: 7,
      tradeNo: _trade,
      totalAmount: cents,
      period: 'monthly',
      status: 0);
  @override
  Future<double?> balance() async => 0;
  @override
  Future<List<PaymentMethodData>> methods() async => const [
        PaymentMethodData(id: '1', name: '支付宝', feePercent: 0),
        PaymentMethodData(id: '9', name: '备用', feePercent: 1.5),
      ];
  @override
  Future<List<OrderData>> orders() async => open;
  @override
  Future<OrderData?> order(String trade) async => _order;
  @override
  Future<bool> cancel(String trade) async {
    cancels.add(trade);
    return true;
  }

  @override
  Future<String?> create(int planId, String period, String? coupon) async {
    creates.add('$planId/$period/$coupon');
    return created ? _trade : null;
  }

  @override
  Future<Map<String, dynamic>?> pay(String trade, String method) async {
    pays.add('$trade/$method');
    return null; // No payment page in tests.
  }
}

Future<void> _open(WidgetTester tester, _Api api) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => showCloudSheet<void>(
                          context,
                          (_) => PlanPurchasePage(
                              plan: _plan,
                              category: PlanCategory.period,
                              api: api)),
                      child: const Text('open')))))));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  test('prices drop empty cents and compare in cents', () {
    expect(formatYuan(20), '¥20');
    expect(formatYuan(18.33), '¥18.33');
    expect(formatYuan(20.5), '¥20.50');
    expect(formatYuan(100), '¥100');
    expect(sameAmount(2000, 20), isTrue);
    expect(sameAmount(1999, 19.99), isTrue);
    expect(sameAmount(1500, 20), isFalse);
    expect(sameAmount(null, 20), isFalse);
    expect(sameAmount(double.nan, 20), isFalse);
  });

  testWidgets('one tap creates one order and opens the chosen payment',
      (tester) async {
    final api = _Api();
    await _open(tester, api);
    expect(find.text('确认订单'), findsOneWidget);
    expect(find.text('¥20'), findsOneWidget);
    await _tap(tester, '备用');
    await _tap(tester, '去付款');
    expect(api.creates, ['7/month_price/null']);
    expect(api.pays, ['$_trade/9']);
    // The payment did not open: stay on the same order, never create another.
    expect(find.text('核对订单'), findsOneWidget);
    await _tap(tester, '付款 ¥20');
    expect(api.creates.length, 1);
    expect(api.pays.length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a different server amount is shown before any payment',
      (tester) async {
    final api = _Api(cents: 1500);
    await _open(tester, api);
    await _tap(tester, '去付款');
    expect(api.creates.length, 1);
    expect(api.pays, isEmpty);
    expect(find.text('付款 ¥15'), findsOneWidget);
  });

  testWidgets('a fully covered order asks before it is activated',
      (tester) async {
    final api = _Api(cents: 0);
    await _open(tester, api);
    await _tap(tester, '去付款');
    expect(api.pays, isEmpty);
    expect(find.text('确认开通'), findsOneWidget);
  });

  testWidgets('an unconfirmed order is never paid', (tester) async {
    final api = _Api(created: false);
    await _open(tester, api);
    await _tap(tester, '去付款');
    expect(api.pays, isEmpty);
    expect(find.text('订单未确认，请先核对待支付订单。'), findsOneWidget);
  });

  testWidgets('an unverified coupon blocks the order', (tester) async {
    final api = _Api();
    await _open(tester, api);
    await _tap(tester, '有优惠码？');
    await tester.enterText(find.byType(TextField), 'SAVE');
    await tester.pumpAndSettle();
    await _tap(tester, '去付款');
    expect(api.creates, isEmpty);
    expect(api.pays, isEmpty);
  });

  testWidgets('an open order must be resumed or cancelled first',
      (tester) async {
    final api = _Api(open: const [
      OrderData(
          planId: 7,
          tradeNo: _trade,
          totalAmount: 2000,
          period: 'monthly',
          status: 0)
    ]);
    await _open(tester, api);
    expect(find.text('去付款'), findsNothing);
    await _tap(tester, '继续付款');
    expect(api.creates, isEmpty);
    expect(api.pays, isEmpty);
    await _tap(tester, '取消订单');
    await _tap(tester, '确认取消');
    expect(api.cancels, [_trade]);
    expect(find.text('去付款'), findsOneWidget);
  });
}

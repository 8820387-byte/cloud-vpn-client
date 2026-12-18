import 'package:fl_clash/clash/dedicated_route.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/xboard/features/payment/pages/payment_gateway_page.dart';
import 'package:fl_clash/xboard/features/payment/widgets/alipay_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _Launcher extends UrlLauncherPlatform {
  @override
  Null get linkDelegate => null;

  final urls = <String>[];
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    urls.add(url);
    return true;
  }
}

void main() {
  const h5 = 'https://pay.ihezu.me/submit.php?order=123';
  const qr = 'https://qr.alipay.com/bax123';
  late _Launcher launcher;
  setUp(() {
    final previous = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher = _Launcher();
    addTearDown(() => UrlLauncherPlatform.instance = previous);
  });

  testWidgets('pending gateway does not mount checkout or launch',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: PaymentGatewayPage(
            paymentUrl: h5, tradeNo: 'test', methodName: '支付宝')));
    expect(find.text('正在获取支付宝付款码…'), findsOneWidget);
    expect(find.byType(AlipayCheckout), findsNothing);
    expect(launcher.urls, isEmpty);
    // Flutter's test HTTP client rejects the request. Let Dio finish so
    // the page also exercises its unresolved H5 fallback.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('在浏览器中打开支付页'), findsOneWidget);
    expect(launcher.urls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('H5 only opens externally by request and QR is visible',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: AlipayCheckout(method: '支付宝', payUrl: h5, qrText: h5))));
    expect(launcher.urls, isEmpty);
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.tap(find.text('在浏览器中打开支付页'));
    await tester.pump();
    expect(launcher.urls, [h5]);
  });

  testWidgets('real QR launches once on Android, even after a rebuild',
      (tester) async {
    for (var i = 0; i < 2; i++) {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: AlipayCheckout(
                  key: const ValueKey(qr),
                  method: '支付宝',
                  payUrl: h5,
                  qrText: qr,
                  qrImage: 'https://example.com/$i'))));
      await tester.pump();
    }
    expect(launcher.urls, [
      'alipays://platformapi/startapp?saId=10000007&qrcode=https%3A%2F%2Fqr.alipay.com%2Fbax123'
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  const group = Group(name: dedicatedGroup, type: GroupType.Fallback);
  const auto = '🚀 自动选择';
  var selected = <String, String>{};
  List<Group> live() => [
        group,
        for (final name in ['GLOBAL', 'Cloud', 'Other'])
          Group(
              name: name,
              type: GroupType.Selector,
              now: selected[name] ?? auto,
              all: [
                const Proxy(name: dedicatedGroup, type: 'Fallback'),
                if (name == 'GLOBAL')
                  const Proxy(name: 'DIRECT', type: 'Direct'),
              ]),
      ];
  test('stale selectors with different members are both reset and verified',
      () async {
    selected = {};
    expect(dedicatedTarget(live()), dedicatedGroup);
    expect(dedicatedSelected(live(), dedicatedGroup), isFalse);
    final result = await selectDedicatedRoute(
        target: dedicatedGroup,
        read: () async => live(),
        select: (name, target) async {
          selected[name] = target;
          return '';
        });
    expect(selected, {'GLOBAL': dedicatedGroup, 'Cloud': dedicatedGroup});
    expect(dedicatedSelected(result, dedicatedGroup), isTrue);
  });
  test('partial core selection cannot report success', () async {
    selected = {'GLOBAL': dedicatedGroup};
    expect(dedicatedSelected(live(), dedicatedGroup), isFalse);
    await expectLater(
        selectDedicatedRoute(
            target: dedicatedGroup,
            read: () async => live(),
            select: (_, __) async => ''),
        throwsStateError);
  });
  test('no dedicated group or ambiguous order never selects a random order',
      () {
    expect(dedicatedTarget([]), isNull);
    final a = group.copyWith(name: '$dedicatedGroup · abc');
    final b = group.copyWith(name: '$dedicatedGroup · def');
    expect(dedicatedTarget([a]), a.name);
    expect(dedicatedTarget([a, b]), isNull);
  });
}

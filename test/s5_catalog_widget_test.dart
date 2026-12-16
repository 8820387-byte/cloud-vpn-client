import 'dart:io';

import 'package:fl_clash/xboard/features/s5/s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 640)),
    (TargetPlatform.windows, const Size(1280, 840)),
  ]) {
    testWidgets('S5 catalog on ${platform.name} previews and cancels locally',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      var networkAttempts = 0;
      await HttpOverrides.runZoned(() async {
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(platform: platform, brightness: Brightness.dark),
          home: const S5Page(showPlans: true),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('S5 独享代理'), findsOneWidget);
        expect(find.text('我的独享'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, '选购套餐'), findsOneWidget);
        expect(find.text('独享住宅 IP'), findsOneWidget);
        expect(find.text('预计 ¥35'), findsOneWidget);
        expect(find.text('备注（选填）'), findsOneWidget);

        await tap(find.byType(DropdownButtonFormField<String>));
        await tap(find.textContaining('香港').hitTestable());
        await tap(find.text('50M'));
        await tap(find.text('3 个月'));
        expect(find.text('¥124 / 月 × 3 个月'), findsOneWidget);
        expect(find.text('预计 ¥372'), findsOneWidget);
        await tap(find.text('立即购买'));
        expect(find.text('确认独享订单'), findsOneWidget);
        expect(find.textContaining('香港 · 50M · 3 个月\n预计 ¥372'), findsOneWidget);
        expect(find.text('确认下单'), findsOneWidget);
        await tap(find.text('返回修改'));

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('正在创建订单…'), findsNothing);
        expect(find.text('已有待核对的订单'), findsNothing);
        expect(find.text('立即购买'), findsOneWidget);
        expect(find.text('预计 ¥372'), findsOneWidget);
        expect(find.text('联系客服 · 咨询开通或续费'), findsOneWidget);
      }, createHttpClient: (_) {
        networkAttempts++;
        throw StateError('Unexpected network access during S5 preview');
      });
      expect(networkAttempts, 0);
    });
  }
}

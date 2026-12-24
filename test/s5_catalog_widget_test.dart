import 'dart:io';
import 'package:fl_clash/xboard/features/online_support/online_support.dart';

import 'package:fl_clash/xboard/features/s5/s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 640)),
    (TargetPlatform.windows, const Size(1280, 840)),
  ]) {
    testWidgets('S5 catalog on ${platform.name} previews and cancels locally', (
      tester,
    ) async {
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
      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform, brightness: Brightness.dark),
              home: const S5Page(showPlans: true),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.widgetWithText(AppBar, '独享住宅 IP'), findsOneWidget);
          expect(find.text('我的独享'), findsOneWidget);
          expect(find.widgetWithText(ChoiceChip, '选购套餐'), findsOneWidget);
          expect(find.text('独享住宅 IP'), findsNWidgets(2));
          expect(find.text('预计 ¥35'), findsOneWidget);
          expect(find.text('备注（选填）'), findsOneWidget);

          for (final name in ['美国', '日本', '韩国', '新加坡', '台湾', '香港']) {
            expect(find.widgetWithText(ChoiceChip, name), findsOneWidget);
          }
          expect(find.textContaining('英国'), findsNothing);
          expect(find.textContaining('50M'), findsNothing);
          expect(find.textContaining('100–200M'), findsNothing);
          expect(find.text('10M · ¥35/月'), findsOneWidget);
          await tap(find.text('20–200M · ¥70/月'));
          expect(find.text('预计 ¥70'), findsOneWidget);
          await tap(find.text('日本'));
          expect(find.text('预计 ¥124'), findsOneWidget);
          await tap(find.text('10M · ¥62/月'));
          expect(find.text('预计 ¥62'), findsOneWidget);
          await tap(find.text('香港'));
          await tap(find.text('20–200M · ¥124/月'));
          await tap(find.text('3 个月'));
          expect(find.text('¥124 / 月 × 3 个月'), findsOneWidget);
          expect(find.text('预计 ¥372'), findsOneWidget);
          await tap(find.text('其他地区，联系客服定制'));
          expect(find.text('在线客服'), findsOneWidget);
          expect(find.textContaining('工单'), findsNothing);
          final chat =
              tester.widget<OnlineSupportPage>(find.byType(OnlineSupportPage));
          expect(chat.subject, '独享住宅 IP 地区定制');
          expect(chat.messageHint, '请填写希望开通的地区、带宽和使用时长。');
          expect(find.text('登录状态已变化，请重新登录后打开客服。'), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.text('预计 ¥372'), findsOneWidget);
          await tap(find.text('立即购买'));
          expect(find.text('确认独享订单'), findsOneWidget);
          expect(
            find.textContaining('香港 · 20–200M · 3 个月\n预计 ¥372'),
            findsOneWidget,
          );
          expect(find.text('确认下单'), findsOneWidget);
          await tap(find.text('返回修改'));

          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('正在创建订单…'), findsNothing);
          expect(find.text('已有待核对的订单'), findsNothing);
          expect(find.text('立即购买'), findsOneWidget);
          expect(find.text('预计 ¥372'), findsOneWidget);
          expect(find.text('联系客服 · 咨询开通或续费'), findsOneWidget);
        },
        createHttpClient: (_) {
          networkAttempts++;
          throw StateError('Unexpected network access during S5 preview');
        },
      );
      expect(networkAttempts, 0);
    });
  }
}

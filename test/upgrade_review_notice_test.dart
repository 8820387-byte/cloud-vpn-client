import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/update_check/services/upgrade_review.dart';
import 'package:fl_clash/xboard/features/update_check/widgets/upgrade_review_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [840.0, 320.0]) {
    testWidgets('failed review leaves the navigator usable at width $width',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 754);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        upgradeGate.notice.value = null;
      });
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        navigatorKey: globalState.navigatorKey,
        builder: (_, navigator) => UpgradeReviewNotice(child: navigator!),
        home: Scaffold(
            body: Center(
          child: TextButton(onPressed: () => taps++, child: const Text('连接页')),
        )),
      ));
      const reason = '请检查登录和订阅，切到「安全模式」（全局），重新选择原独享线路后点「复核」。';
      upgradeGate.notice.value = reason;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining(reason), findsOneWidget);
      expect(find.text('复核'), findsOneWidget);
      expect(tester.getTopLeft(find.text('复核')).dy,
          lessThan(tester.getTopLeft(find.byType(Scaffold)).dy));
      expect(tester.getSize(find.byType(Scaffold)).height, greaterThan(500));
      await tester.tap(find.text('连接页'));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(find.bySemanticsLabel('放弃本次复核'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
      expect(find.text('放弃本次升级复核？'), findsOneWidget);
      await tester.tap(find.text('保留保护'));
      await tester.pumpAndSettle();
      expect(upgradeGate.notice.value, reason);
      tester.view.physicalSize = Size(width + 200, 650);
      await tester.pumpAndSettle();
      expect(find.text('连接页'), findsOneWidget);
      expect(tester.takeException(), isNull);
      upgradeGate.notice.value = null;
      await tester.pumpAndSettle();
      expect(find.text('复核'), findsNothing);
      expect(tester.getSize(find.byType(Scaffold)).height, 650);
    });
  }
}

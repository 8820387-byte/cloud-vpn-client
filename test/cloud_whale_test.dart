import 'dart:io';

import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_whale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Only startup uses the animated whale illustration', () {
    expect(File(CloudWhale.art).lengthSync(), greaterThan(1000));
    for (final page in [
      'auth/pages/login_page.dart',
      'shared/widgets/cloud_connection.dart',
      'shared/widgets/cloud_design.dart',
    ]) {
      final source = File('lib/xboard/features/$page').readAsStringSync();
      expect(source, isNot(contains('CloudWhale')), reason: page);
      expect(source, isNot(contains(CloudWhale.art)), reason: page);
    }
  });
  for (final dark in [false, true]) {
    testWidgets('Original landscape and horizon, dark mode $dark', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: ListView(
              children: [
                CloudConnection(
                  active: false,
                  busy: false,
                  status: '未连接',
                  time: null,
                  pauseTime: null,
                  onToggle: () {},
                  onPause: (_) {},
                ),
                const CloudHorizon(title: '我的账户', subtitle: ''),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scene = dark ? 'nocturne' : 'dawn';
      expect(
        find.image(AssetImage('assets/images/cloud_$scene.webp')),
        findsOneWidget,
      );
      final header = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(CloudHorizon),
              matching: find.byType(Container),
            )
            .first,
      );
      final decoration = header.decoration! as BoxDecoration;
      expect(
        decoration.image!.image,
        const AssetImage('assets/images/cloud_horizon.webp'),
      );
      expect(find.byType(CloudWhale), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final still in [false, true]) {
    testWidgets('entry illustration stays responsive, reduce motion $still', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: still),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 264,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CloudWhale(),
                      TextButton(
                        onPressed: () => taps++,
                        child: const Text('Login'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(find.byType(CloudWhale)), const Size(264, 164));
      final motion = tester.widget<TweenAnimationBuilder<double>>(
        find.byType(TweenAnimationBuilder<double>),
      );
      expect(motion.duration == Duration.zero, still);
      await tester.tap(find.text('Login'));
      expect(taps, 1);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

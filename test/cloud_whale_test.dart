import 'dart:io';

import 'package:fl_clash/xboard/features/shared/widgets/cloud_whale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Cloud artwork replaced the previous entry images', () {
    expect(File(CloudWhale.art).lengthSync(), greaterThan(1000));
    for (final name in [
      'cloud_dawn.webp',
      'cloud_nocturne.webp',
      'cloud_horizon.webp',
      'icon_white.png',
      'icon_black.png',
    ]) {
      expect(File('assets/images/$name').existsSync(), isFalse);
    }
  });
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
                      const CloudWhale(compact: true),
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
      expect(tester.getSize(find.byType(CloudWhale)), const Size(264, 104));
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

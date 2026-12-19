import 'dart:async';

import 'package:fl_clash/common/network_protection.dart';
import 'package:fl_clash/views/config/protection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('validation without a transport change wakes the tunnel once',
      (tester) async {
    bool? response = true;
    var refreshes = 0;
    final monitor = WifiLoginMonitor(() async => response);
    addTearDown(monitor.dispose);
    monitor.addListener(() {
      if (!monitor.value) refreshes++;
    });
    await monitor.check();
    expect(monitor.value, isTrue);
    response = null;
    await tester.pump(const Duration(seconds: 2));
    expect(monitor.value, isTrue);
    expect(refreshes, 0);
    response = false;
    await tester.pump(const Duration(seconds: 4));
    expect(monitor.value, isFalse);
    expect(refreshes, 1);
    await monitor.check();
    await tester.pump(const Duration(minutes: 1));
    expect(refreshes, 1);
  });

  testWidgets('resume events coalesce and the portal wait is bounded',
      (tester) async {
    var reads = 0;
    final monitor = WifiLoginMonitor(() async {
      reads++;
      return true;
    });
    addTearDown(monitor.dispose);
    monitor.schedule();
    monitor.schedule();
    await tester.pump(const Duration(milliseconds: 699));
    expect(reads, 0);
    await tester.pump(const Duration(milliseconds: 1));
    for (final seconds in [2, 4, 8, 16, 40]) {
      await tester.pump(Duration(seconds: seconds));
    }
    expect(reads, 5);
    monitor.schedule();
    monitor.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 5);
  });

  testWidgets('obsolete and offline responses cannot clear a new portal',
      (tester) async {
    var pending = Completer<bool?>();
    final monitor = WifiLoginMonitor(() => pending.future);
    final first = monitor.check();
    final old = pending;
    pending = Completer<bool?>()..complete(true);
    await monitor.check();
    old.complete(false);
    expect(await first, isNull);
    expect(monitor.value, isTrue);
    pending = Completer<bool?>();
    final last = monitor.check();
    monitor.cancel();
    pending.complete(false);
    expect(await last, isNull);
    expect(monitor.value, isTrue);
    monitor.dispose();
  });

  testWidgets('timeout preserves pending status and disposal cancels retries',
      (tester) async {
    var reads = 0;
    final late = Completer<bool?>();
    final monitor = WifiLoginMonitor(() {
      reads++;
      return reads == 1 ? Future.value(true) : late.future;
    });
    await monitor.check();
    final timed = monitor.check();
    await tester.pump(const Duration(seconds: 3));
    expect(await timed, isNull);
    late.complete(false);
    await tester.pump();
    expect(monitor.value, isTrue);
    monitor.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 2);
  });

  testWidgets('unknown or pending Android state cannot dismiss the notice',
      (tester) async {
    const channel = MethodChannel('app');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    bool? response = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (response == null) throw PlatformException(code: 'unavailable');
      return response;
    });
    addTearDown(() {
      wifiLogin.cancel();
      wifiLogin.value = false;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: WifiLoginNotice())));
    await wifiLogin.check();
    await tester.pump();
    expect(find.text('此 Wi-Fi 需要登录'), findsOneWidget);
    response = null;
    await tester.tap(find.text('登录后恢复 VPN'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法确认'), findsOneWidget);
    expect(find.text('此 Wi-Fi 需要登录'), findsOneWidget);
    response = false;
    await wifiLogin.check();
    await tester.pump();
    expect(find.text('此 Wi-Fi 需要登录'), findsNothing);
    expect(calls, everyElement('needsWifiLogin'));
    wifiLogin.cancel();
  });

  test('pause and cancellation during async work never schedule a retry',
      () async {
    for (final pause in [true, false]) {
      bool running = true;
      late NetworkRecovery job;
      job = NetworkRecovery(
        active: () => running,
        refresh: () async => true,
        verify: () async {
          if (pause) {
            running = false;
          } else {
            job.cancel();
          }
          return false;
        },
        onFailure: () => fail('stale failure'),
        wait: (_) async => fail('stale retry'),
      );
      await job.changed();
    }
  });
}

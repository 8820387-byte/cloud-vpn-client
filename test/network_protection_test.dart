import 'package:fl_clash/common/network_protection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('strict route starts with upstream default and allows explicit changes',
      () {
    final tun = <String, dynamic>{'strict-route': true, 'enable': false};
    NetworkProtection.patchTun(tun, null);
    expect(tun['strict-route'], isTrue);
    NetworkProtection.patchTun(tun, false);
    expect(tun['strict-route'], isFalse);
    NetworkProtection.patchTun(tun, true);
    expect(tun, {'strict-route': true, 'enable': false});
  });
  test('Android status never claims a lock without the OS response', () async {
    const channel = MethodChannel('app');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await NetworkProtection.status(), AndroidProtection.unknown);
    for (final state in AndroidProtection.values) {
      messenger.setMockMethodCallHandler(channel, (call) async => state.name);
      expect(await NetworkProtection.status(), state);
    }
    messenger.setMockMethodCallHandler(
        channel, (call) async => throw PlatformException(code: 'unsupported'));
    expect(await NetworkProtection.status(), AndroidProtection.unknown);
    expect(await NetworkProtection.androidAction('openVpnSettings'), isFalse);
  });
  test('backoff is bounded and the final failure is reported once', () async {
    final waits = <int>[];
    int calls = 0, failed = 0;
    final job = NetworkRecovery(
        active: () => true,
        refresh: () async {
          calls++;
          return false;
        },
        wait: (d) async {
          waits.add(d.inSeconds);
        },
        onFailure: () => failed++);
    await job.changed();
    expect(calls, 5);
    expect(waits, [2, 4, 8, 16]);
    expect(failed, 1);
  });
  test('cancelling a pending retry never restarts VPN', () async {
    late NetworkRecovery job;
    int calls = 0;
    job = NetworkRecovery(
        active: () => true,
        refresh: () async {
          calls++;
          throw Exception();
        },
        wait: (d) async {
          job.cancel();
        },
        onFailure: () => fail('cancelled'));
    await job.changed();
    expect(calls, 1);
  });
  test('recovery stops immediately on success or manual pause', () async {
    int calls = 0;
    bool active = true;
    final job = NetworkRecovery(
        active: () => active,
        refresh: () async => ++calls == 2,
        wait: (d) async {},
        onFailure: () => fail('should not fail'));
    await job.changed();
    active = false;
    await job.changed();
    expect(calls, 2);
  });
  test('a reset without a working exit continues backoff', () async {
    int resets = 0, probes = 0;
    final waits = <int>[];
    final job = NetworkRecovery(
        active: () => true,
        refresh: () async {
          resets++;
          return true;
        },
        verify: () async => ++probes == 3,
        wait: (d) async {
          waits.add(d.inSeconds);
        },
        onFailure: () => fail('not expected'));
    await job.changed();
    expect(resets, 3);
    expect(probes, 3);
    expect(waits, [2, 4]);
  });
  test('cancel between reset and probe suppresses outbound check', () async {
    late NetworkRecovery job;
    job = NetworkRecovery(
        active: () => true,
        refresh: () async {
          job.cancel();
          return true;
        },
        verify: () async => fail('cancelled'),
        onFailure: () => fail('cancelled'));
    await job.changed();
  });
}

import 'package:fl_clash/models/profile.dart' as profile;
import 'package:fl_clash/xboard/features/auth/models/auth_state.dart';
import 'package:fl_clash/xboard/features/subscription/services/subscription_status_service.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart' show SubscriptionData;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = SubscriptionStatusService();

  SubscriptionStatusResult status({
    Duration? left,
    int? total,
    int? up,
    int? down,
    profile.SubscriptionInfo? cached,
  }) =>
      service.checkSubscriptionStatus(
        userState: UserAuthState(
          isAuthenticated: true,
          subscriptionInfo: SubscriptionData(
            expiredAt: left == null ? null : DateTime.now().add(left),
            transferEnable: total,
            u: up,
            d: down,
          ),
        ),
        profileSubscriptionInfo: cached,
      );

  void expectState(
      SubscriptionStatusResult result, SubscriptionStatusType expected) {
    expect(result.type, expected);
    expect(service.shouldShowStartupDialog(result),
        expected != SubscriptionStatusType.valid);
  }

  test('a partial final day does not block subscription import', () {
    final near = status(left: const Duration(minutes: 5), total: 100, up: 95);
    expectState(near, SubscriptionStatusType.valid);
    expect(near.remainingDays, 0);
    expectState(
        status(left: const Duration(hours: 23)), SubscriptionStatusType.valid);
    expectState(
        status(left: const Duration(days: 2)), SubscriptionStatusType.valid);
  });

  test('expiration at the cutoff still takes precedence over quota', () {
    expectState(status(left: Duration.zero), SubscriptionStatusType.expired);
    expectState(status(left: const Duration(seconds: -10), total: 20, up: 20),
        SubscriptionStatusType.expired);
  });

  test('only integer byte exhaustion blocks traffic', () {
    expectState(
        status(total: 100, up: 15, down: 80), SubscriptionStatusType.valid);
    const large = 1 << 54;
    expectState(
        status(total: large, down: large - 1), SubscriptionStatusType.valid);
    expectState(
        status(total: 100, up: 20, down: 80), SubscriptionStatusType.exhausted);
    expectState(
        status(total: 100, up: 1, down: 100), SubscriptionStatusType.exhausted);
    expectState(status(total: 0, down: 200), SubscriptionStatusType.valid);
  });

  test('expiry reminders cannot override quota exhaustion', () {
    for (final left in [const Duration(minutes: 5), const Duration(days: 2)]) {
      expectState(status(left: left, total: 100, up: 30, down: 70),
          SubscriptionStatusType.exhausted);
    }
  });

  test('fresh panel data supersedes stale profile after renewal or reset', () {
    const cached = profile.SubscriptionInfo(expire: 1, total: 10, download: 10);
    expectState(
        status(
            left: const Duration(days: 5),
            total: 20,
            up: 0,
            down: 0,
            cached: cached),
        SubscriptionStatusType.valid);
    expectState(status(cached: cached), SubscriptionStatusType.expired);
  });

  test('profile-only traffic follows the same quota boundary', () {
    expectState(
        status(
            cached: const profile.SubscriptionInfo(total: 100, download: 95)),
        SubscriptionStatusType.valid);
    expectState(
        status(
            left: const Duration(days: 2),
            cached: const profile.SubscriptionInfo(
                total: 100, upload: 60, download: 40)),
        SubscriptionStatusType.exhausted);
  });

  test('missing authentication and subscription remain distinct', () {
    final anonymous =
        service.checkSubscriptionStatus(userState: const UserAuthState());
    expect(anonymous.type, SubscriptionStatusType.notLoggedIn);
    expect(service.shouldShowStartupDialog(anonymous), isFalse);
    expectState(
        service.checkSubscriptionStatus(
            userState: const UserAuthState(isAuthenticated: true)),
        SubscriptionStatusType.noSubscription);
  });
}

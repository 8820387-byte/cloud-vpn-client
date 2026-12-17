import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group, Proxy;
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_installer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final epoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final now = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);

  final validGuardPayload = {
    'version': 1,
    'state': 'verified',
    'exit_ip': '198.51.100.42',
    'checked_at': epoch - 30,
    'valid_until': epoch + 600,
    'candidates': [
      {'name': 'S5-Entry-Tokyo', 'front_name': 'Tokyo', 'ok': true, 'ms': 38},
      {'name': 'S5-Entry-Osaka', 'front_name': 'Osaka', 'ok': true, 'ms': 52},
    ],
  };

  const validGroups = [
    Group(
      name: 'GLOBAL',
      type: GroupType.Selector,
      all: [Proxy(name: '🔒 我的独享', type: 'Fallback')],
    ),
    Group(
      name: '🔒 我的独享',
      type: GroupType.Fallback,
      now: 'S5-Entry-Tokyo',
      all: [
        Proxy(name: 'S5-Entry-Tokyo', type: 'Hysteria2'),
        Proxy(name: 'S5-Entry-Osaka', type: 'Hysteria2'),
      ],
    ),
  ];

  final s5Snapshot = PendingUpgradeSnapshot(
    fromVersion: '2.6.1',
    fromBuildNumber: 2025091115,
    targetVersion: '2.6.2',
    targetBuildNumber: 2026121701,
    accountEmail: 'vip@cloud.ihezu.me',
    subscriptionUrl: 'https://cloud.ihezu.me/api/v1/client/subscribe?token=vip',
    proxyMode: 'global',
    selectedProxyName: '🔒 我的独享',
    s5OrderId: 'order-s5-101',
    s5ExpectedExitIp: '198.51.100.42',
    s5GroupName: '🔒 我的独享',
    createdAt: now,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('升级后原登录态、订阅及独享 S5 固定出口均复核通过', () {
    final result = PostUpgradeVerifier.evaluate(
      snapshot: s5Snapshot,
      currentAccountEmail: 'vip@cloud.ihezu.me',
      currentSubscriptionUrl:
          'https://cloud.ihezu.me/api/v1/client/subscribe?token=vip',
      currentProxyMode: 'global',
      hasActiveS5Order: true,
      activeS5OrderId: 'order-s5-101',
      activeS5ExpectedExitIp: '198.51.100.42',
      s5GuardPayload: validGuardPayload,
      currentGroups: validGroups,
      now: now,
    );

    expect(result.status, PostUpgradeStatus.verified);
    expect(result.mustBlockAutoFallbackToNormalNodes, isFalse);
    expect(result.matchedS5GroupName, '🔒 我的独享');
  });

  test('升级后独享订单过期、固定出口 IP 变化或入口校验失效时必须明确失败，严禁自动切普通节点', () {
    // 1. 原独享订单过期/不存在
    final expiredRes = PostUpgradeVerifier.evaluate(
      snapshot: s5Snapshot,
      currentAccountEmail: 'vip@cloud.ihezu.me',
      currentSubscriptionUrl:
          'https://cloud.ihezu.me/api/v1/client/subscribe?token=vip',
      currentProxyMode: 'global',
      hasActiveS5Order: false,
      activeS5OrderId: null,
      activeS5ExpectedExitIp: null,
      s5GuardPayload: validGuardPayload,
      currentGroups: validGroups,
      now: now,
    );
    expect(expiredRes.status, PostUpgradeStatus.s5VerificationFailed);
    expect(expiredRes.mustBlockAutoFallbackToNormalNodes, isTrue);

    // 2. 固定出口 IP 发生变化
    final ipChangedRes = PostUpgradeVerifier.evaluate(
      snapshot: s5Snapshot,
      currentAccountEmail: 'vip@cloud.ihezu.me',
      currentSubscriptionUrl:
          'https://cloud.ihezu.me/api/v1/client/subscribe?token=vip',
      currentProxyMode: 'global',
      hasActiveS5Order: true,
      activeS5OrderId: 'order-s5-101',
      activeS5ExpectedExitIp: '203.0.113.99',
      s5GuardPayload: validGuardPayload,
      currentGroups: validGroups,
      now: now,
    );
    expect(ipChangedRes.status, PostUpgradeStatus.s5VerificationFailed);
    expect(ipChangedRes.mustBlockAutoFallbackToNormalNodes, isTrue);

    // 3. S5 校验已过期或仅剩普通节点分组
    const normalOnlyGroups = [
      Group(
        name: 'GLOBAL',
        type: GroupType.Selector,
        all: [Proxy(name: 'Seoul-Normal', type: 'Hysteria2')],
      ),
    ];
    final fallbackOnlyRes = PostUpgradeVerifier.evaluate(
      snapshot: s5Snapshot,
      currentAccountEmail: 'vip@cloud.ihezu.me',
      currentSubscriptionUrl:
          'https://cloud.ihezu.me/api/v1/client/subscribe?token=vip',
      currentProxyMode: 'global',
      hasActiveS5Order: true,
      activeS5OrderId: 'order-s5-101',
      activeS5ExpectedExitIp: '198.51.100.42',
      s5GuardPayload: validGuardPayload,
      currentGroups: normalOnlyGroups,
      now: now,
    );
    expect(fallbackOnlyRes.status, PostUpgradeStatus.s5VerificationFailed);
    expect(fallbackOnlyRes.mustBlockAutoFallbackToNormalNodes, isTrue);
  });
}

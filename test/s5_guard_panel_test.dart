import 'package:fl_clash/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show Group, Proxy, Profile, ClashConfig;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/auth/models/auth_state.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:fl_clash/xboard/features/s5/s5_models.dart';
import 'package:fl_clash/xboard/features/s5/s5_guard_panel.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart' show SubscriptionData;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _profile = Profile(
    id: 'mock',
    url: 'https://test.invalid/',
    autoUpdateDuration: Duration(hours: 6));
const _groups = [
  Group(
      name: 'GLOBAL',
      type: GroupType.Selector,
      now: 'other',
      all: [Proxy(name: 'owned', type: 'Fallback')]),
  Group(name: 'owned', type: GroupType.Fallback, now: 'A', all: [
    Proxy(name: 'A', type: 'Hysteria2'),
    Proxy(name: 'B', type: 'Hysteria2')
  ]),
];

class _User extends XBoardUserAuthNotifier {
  @override
  UserAuthState build() => const UserAuthState(
      isAuthenticated: true,
      subscriptionInfo:
          SubscriptionData(subscribeUrl: 'https://test.invalid/'));
}

class _Groups extends Groups {
  @override
  List<Group> build() => _groups;
}

class _Config extends PatchClashConfig {
  final Mode mode;
  _Config(this.mode);
  @override
  ClashConfig build() => ClashConfig(mode: mode);
}

class _Id extends CurrentProfileId {
  @override
  String build() => _profile.id;
}

class _SelectionSpy implements AppController {
  int calls = 0;
  bool checked = false;
  @override
  Future<bool> selectS5Group(
      {required String profileId,
      required String proxyName,
      required bool Function(List<Group>) stillValid}) async {
    calls++;
    checked = proxyName == 'owned' &&
        profileId == _profile.id &&
        stillValid(_groups) &&
        !stillValid([]);
    return checked;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final epoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  S5Order read({int id = 8}) => S5Order.fromJson({
        'id': id,
        'state': '已开通',
        'expires': epoch + 800,
        's5_guard': {
          'version': 1,
          'state': 'verified',
          'exit_ip': '192.0.2.8',
          'checked_at': epoch - 10,
          'valid_until': epoch + 300,
          'candidates': [
            {'name': 'A', 'front_name': 'Tokyo', 'ok': true},
            {'name': 'B', 'front_name': 'Osaka', 'ok': true}
          ]
        }
      });

  testWidgets('selection refuses a profile never applied to the core',
      (tester) async {
    late AppController controller;
    await tester.pumpWidget(ProviderScope(
        overrides: [currentProfileIdProvider.overrideWith(_Id.new)],
        child: Consumer(builder: (context, ref, _) {
          controller = AppController(context, ref);
          return const SizedBox();
        })));
    expect(
        await controller.selectS5Group(
            profileId: _profile.id,
            proxyName: 'owned',
            stillValid: (_) => true),
        isFalse);
  });

  for (final (mode, changed, other) in [
    (Mode.global, false, false),
    (Mode.global, true, false),
    (Mode.rule, false, false),
    (Mode.global, false, true)
  ]) {
    testWidgets(
        'guard panel $mode, changed order $changed, other account $other',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final spy = _SelectionSpy();
      globalState.appController = spy;
      var refreshed = false;
      await tester.pumpWidget(ProviderScope(
          overrides: [
            groupsProvider.overrideWith(_Groups.new),
            currentProfileProvider.overrideWith((_) => other
                ? _profile.copyWith(url: 'https://other.invalid/')
                : _profile),
            patchClashConfigProvider.overrideWith(() => _Config(mode)),
            xboardUserProvider.overrideWith(_User.new),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: Padding(
                      padding: const EdgeInsets.all(48),
                      child: S5GuardPanel(
                          order: read(),
                          loadOrders: () async => [read(id: changed ? 9 : 8)],
                          refresh: () => refreshed = true))))));
      await tester.pumpAndSettle();
      expect(find.text('服务端已验证 2 个入口'), findsOneWidget);
      final button = find.text('选用独享住宅 IP');
      if (mode == Mode.global && !other) {
        expect(button, findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(spy.calls, changed ? 0 : 1);
        expect(spy.checked, !changed);
        expect(refreshed, changed);
      } else {
        expect(button, findsNothing);
        expect(spy.calls, 0);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

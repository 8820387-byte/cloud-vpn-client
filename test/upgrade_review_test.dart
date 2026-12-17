import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group, Proxy;
import 'package:fl_clash/xboard/features/s5/s5_models.dart';
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_installer.dart';
import 'package:fl_clash/xboard/features/update_check/services/upgrade_review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const group = '🔒 我的独享 · 123456789abc';
const a = '🔒 独享 · 入口一';
const b = '🔒 独享 · 入口二';
const ip = '198.51.100.10';

UpgradeRoute route(
        {String? name = group,
        String account = 'demo@example.org',
        String url = 'https://example.org/subscription/demo',
        Mode mode = Mode.global,
        bool valid = true}) =>
    (
      account: account,
      subscription: url,
      profileId: 'p1',
      mode: mode,
      selection: name,
      validSubscription: valid,
    );

List<Group> groups([String selected = group]) => [
      Group(
          name: 'GLOBAL',
          type: GroupType.Selector,
          now: selected,
          all: const [
            Proxy(name: group, type: 'Fallback'),
            Proxy(name: 'Normal', type: 'Hysteria2')
          ]),
      const Group(name: group, type: GroupType.Fallback, now: a, all: [
        Proxy(name: a, type: 'Hysteria2'),
        Proxy(name: b, type: 'Hysteria2')
      ]),
    ];

S5Order order(
    {int id = 42,
    String exitIp = ip,
    bool shared = false,
    bool expired = false,
    bool stale = false}) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return S5Order.fromJson({
    'id': id,
    'state': '已开通',
    'expires': now + (expired ? -2 : 3600),
    's5_info': {'exit_ip': exitIp, 'shared': shared},
    's5_guard': {
      'version': 1,
      'state': 'verified',
      'exit_ip': exitIp,
      'checked_at': now - 30,
      'valid_until': now + (stale ? -1 : 90),
      'candidates': [
        for (final name in [a, b]) {'name': name, 'ok': true}
      ],
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late UpgradeRoute current;
  late List<Group> live;
  late List<S5Order> rows;
  late UpgradeReview review;
  late UpgradeGate gate;
  late ExitProbe probe;
  late int didProbe, requests, prepares;

  Future<void> prepare() async {
    prepares++;
  }

  Future<PendingUpgradeSnapshot> capture() => review.capture(
      fromVersion: '2.6.1',
      fromBuild: 101,
      targetVersion: '2.6.2',
      targetBuild: 102);
  Future<void> handoff() async {
    await PostUpgradeVerifier.savePendingSnapshot(await capture());
    await gate.initialize('2.6.2', 102, current.selection);
    expect(gate.blocked, isTrue);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gate = UpgradeGate();
    current = route();
    live = groups();
    rows = [order()];
    didProbe = requests = prepares = 0;
    probe = (o, name) async => name == group && o.exitIp == ip;
    review = UpgradeReview(
      route: () => current,
      groups: () async => live,
      orders: () async {
        requests++;
        return rows;
      },
      probe: (o, g) async {
        didProbe++;
        return probe(o, g);
      },
    );
  });

  test(
      'signed update handoff pins identity, group, order and IP without storing the subscription',
      () async {
    await handoff();
    final saved = (await PostUpgradeVerifier.loadPendingSnapshot())!;
    expect(saved.s5OrderId, '42');
    expect(saved.s5GroupName, group);
    expect(saved.s5ExpectedExitIp, ip);
    final data = jsonEncode(saved.toJson());
    expect(data, isNot(contains(current.account!)));
    expect(data, isNot(contains(current.subscription!)));
    expect(await gate.check(review, prepare), isTrue);
    expect(gate.blocked, isFalse);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNull);
    expect([prepares, requests, didProbe], [1, 2, 1]);
    final tile = UpgradeGate();
    await tile.initialize('2.6.2', 102, group, service: true);
    expect(tile.blocked, isFalse);
  });

  test(
      'Android tile and a second startup stay blocked until a fresh successful retry',
      () async {
    await handoff();
    probe = (_, __) async => false;
    expect(await gate.check(review, prepare), isFalse);
    expect(gate.notice.value, contains('实测'));
    for (final service in [true, false]) {
      gate = UpgradeGate();
      await gate.initialize('2.6.2', 102, group, service: service);
      expect(gate.blocked, isTrue);
    }
    probe = (_, __) async => true;
    expect(await gate.check(review, prepare), isTrue);
    expect(didProbe, 2);
  });

  test('ambiguous or unsafe selection never degrades to an ordinary snapshot',
      () async {
    for (final r in [
      route(name: a),
      route(name: null),
      route(mode: Mode.rule),
      route(valid: false),
      route(name: 'Normal')
    ]) {
      current = r;
      await expectLater(capture(), throwsA(isA<ReviewFailure>()));
    }
    current = route();
    rows = [order(), order(id: 43)];
    await expectLater(capture(), throwsA(isA<ReviewFailure>()));
    live = groups('Normal');
    await expectLater(capture(), throwsA(isA<ReviewFailure>()));
  });

  test(
      'lost order, changed IP, stale guard, shared and expired plans never enter the exit probe',
      () async {
    await handoff();
    for (final bad in <List<S5Order>>[
      [],
      [order(id: 45)],
      [order(), order()],
      [order(exitIp: '203.0.113.8')],
      [order(stale: true)],
      [order(shared: true)],
      [order(expired: true)]
    ]) {
      rows = bad;
      expect(await gate.check(review, prepare), isFalse);
      expect(gate.blocked, isTrue);
    }
    expect(didProbe, 0);
  });

  test(
      'wrong account, URL, subscription state, mode, persisted group or live GLOBAL blocks',
      () async {
    await handoff();
    for (final r in [
      route(account: 'other@example.org'),
      route(url: 'https://example.org/new'),
      route(mode: Mode.rule),
      route(name: 'Normal'),
      route(valid: false)
    ]) {
      current = r;
      expect(await gate.check(review, prepare), isFalse);
    }
    current = route();
    live = groups('Normal');
    expect(await gate.check(review, prepare), isFalse);
    expect(didProbe, 0);
  });

  test(
      'changing groups during the request is detected, concurrent starts share a single review',
      () async {
    await handoff();
    final wait = Completer<bool>();
    final entered = Completer<void>();
    probe = (_, __) {
      entered.complete();
      return wait.future;
    };
    final first = gate.check(review, prepare);
    final second = gate.check(review, prepare);
    await entered.future;
    await gate.abandon();
    expect(gate.blocked, isTrue);
    live = groups('Normal');
    wait.complete(true);
    expect(await first, isFalse);
    expect(await second, isFalse);
    expect(didProbe, 1);
  });

  test('corrupt storage blocks connection until explicit reset', () async {
    SharedPreferences.setMockInitialValues(
        {PendingUpgradeSnapshot.storageKey: '{'});
    await gate.initialize('2.6.2', 102, group);
    expect(await gate.check(review, prepare), isFalse);
    expect(gate.blocked, isTrue);
    await gate.abandon();
    expect(gate.blocked, isFalse);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNull);
    expect(didProbe, 0);
  });

  test('ordinary users never make S5 requests', () async {
    current = route(name: 'Normal');
    live = groups('Normal');
    await handoff();
    expect(await gate.check(review, prepare), isTrue);
    expect([prepares, requests, didProbe], [0, 0, 0]);
  });

  test('a cancelled Android system installer never marks an upgrade successful',
      () async {
    await PostUpgradeVerifier.savePendingSnapshot(await capture());
    await gate.initialize('2.6.1', 101, group);
    expect(gate.blocked, isFalse);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNotNull);
    final newer = UpgradeGate();
    await newer.initialize('2.6.2', 102, group);
    expect(newer.blocked, isTrue);
    expect(await newer.check(review, prepare), isTrue);
  });

  test(
      'first manual install pins the initial guard even if the first probe fails',
      () async {
    await gate.initialize('2.6.2', 102, group);
    expect(gate.blocked, isTrue);
    probe = (_, __) async => false;
    expect(await gate.check(review, prepare), isFalse);
    gate = UpgradeGate();
    await gate.initialize('2.6.2', 102, 'Normal');
    rows = [order(exitIp: '203.0.113.8')];
    probe = (_, __) async => true;
    expect(await gate.check(review, prepare), isFalse);
    expect(gate.blocked, isTrue);
    expect(didProbe, 1);
  });

  test('unexpected intermediate or rolled-back build cannot consume a snapshot',
      () async {
    await PostUpgradeVerifier.savePendingSnapshot(await capture());
    await gate.initialize('2.6.0', 100, group);
    expect(await gate.check(review, prepare), isFalse);
    expect(await PostUpgradeVerifier.loadPendingSnapshot(), isNotNull);
    expect(didProbe, 0);
  });
}

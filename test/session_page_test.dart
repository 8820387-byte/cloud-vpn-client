import 'package:fl_clash/xboard/features/sessions/session_page.dart';
import 'package:fl_clash/xboard/features/sessions/session_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class LocalService implements SessionService {
  int removals = 0;
  @override
  Future<List<LoginSession>> list() async => [
        const LoginSession(1, null, null, true),
        const LoginSession(2, null, null, false),
      ];
  @override
  Future<List<LoginSession>> remove(LoginSession target) async {
    if (target.id != 2) {
      throw StateError('Unexpected session');
    }
    removals++;
    return [(await list()).first];
  }

  @override
  Future<String> link() async => throw UnimplementedError();
  @override
  void dispose() {}
}

void main() {
  test('only active sessions, sorted, with ambiguity rejected', () {
    final rows = LoginSession.parse([
      {'id': 2, 'expires_at': '2026-01-01T00:00:00Z'},
      {'id': '4', 'created_at': '2025-12-01T00:00:00Z'},
      {'id': 3, 'last_used_at': '2026-01-02T00:00:00Z', 'current': true}
    ], DateTime.utc(2026, 1, 2));
    expect(rows.map((r) => r.id), [3, 4]);
    expect(rows.first.current, isTrue);
    for (final bad in [
      null,
      [
        {'id': 0}
      ],
      [
        {'id': 2},
        {'id': '2'}
      ],
      [
        {'id': 3, 'expires_at': 'bad'}
      ]
    ]) {
      expect(() => LoginSession.parse(bad, DateTime.now()),
          throwsA(isA<SessionFailure>()));
    }
  });
  test(
      'only canonical first party login links, no extra parameters or credentials',
      () {
    final sample =
        'https://cloud.ihezu.me/#/login?verify=${'a' * 32}&redirect=dashboard';
    expect(checkedLoginLink(sample) == sample, isTrue);
    for (final bad in [
      null,
      '$sample&other=true',
      sample.replaceFirst('https', 'http'),
      sample.replaceFirst('.me/', '.me.example.invalid/'),
      sample.replaceFirst('.me/', '.me@example.invalid/'),
      sample.replaceFirst('dashboard', 'other'),
      sample.replaceFirst('verify=', 'verify=x&verify=')
    ]) {
      expect(() => checkedLoginLink(bad), throwsA(isA<SessionFailure>()));
    }
  });
  testWidgets(
      'session revocation requires explicit confirmation and hides current action',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final client = LocalService();
    await tester.pumpWidget(MaterialApp(home: SessionPage(client: client)));
    await tester.pumpAndSettle();
    expect(find.text('退出此登录'), findsOneWidget);
    expect(find.text('生成一次性登录码'), findsNothing);
    for (final action in ['取消', '确认退出']) {
      await tester.ensureVisible(find.text('退出此登录'));
      await tester.tap(find.text('退出此登录'));
      await tester.pumpAndSettle();
      expect(client.removals, 0);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(client.removals, 1);
    expect(find.text('退出此登录'), findsNothing);
    expect(find.text('当前登录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

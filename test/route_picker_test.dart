import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart' hide Scaffold;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_sheet.dart';
import 'package:fl_clash/xboard/features/shared/widgets/route_picker.dart';
import 'package:fl_clash/common/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _names = ['🚀 自动选择', '🇭🇰 香港', '🇹🇼 台湾', '🇸🇬 新加坡', '🇯🇵 日本', '🇺🇸 美国'];

class _Groups extends Groups {
  @override
  List<Group> build() => [
        Group(
            type: GroupType.Selector,
            name: 'Cloud',
            now: _names.first,
            all: [for (final n in _names) Proxy(name: n, type: 'URLTest')]),
      ];
}

void main() {
  setUpAll(() {
    globalState.config = Config(themeProps: defaultThemeProps);
    globalState.appState = AppState(
        version: 11,
        viewSize: const Size(390, 844),
        requests: FixedList(maxLength),
        logs: FixedList(maxLength),
        traffics: FixedList(30),
        totalTraffic: Traffic(),
        brightness: Brightness.light);
  });

  test('labels drop the emoji but keep the policy meaning', () {
    expect(routeLook('🇯🇵 日本').title, '日本');
    expect(routeLook('🇯🇵 日本').art, 'jp');
    expect(routeLook('🛡 美国 · 保底').title, '美国 · 保底');
    expect(routeLook('🚀 自动选择').art, 'globe');
    expect(routeLook('🔒 我的独享').note, '固定出口，仅你使用');
    expect(routeLook('🏡 共享住宅').title, '共享住宅 IP');
    expect(routeLook('🇦🇹 奥地利').art, isNull);
  });

  test('automatic selection stays first and starred routes follow', () {
    final all = [for (final n in _names) Proxy(name: n, type: 'URLTest')];
    expect(orderRoutes(all, {'🇺🇸 美国'}, '').map((p) => p.name).take(3),
        ['🚀 自动选择', '🇺🇸 美国', '🇭🇰 香港']);
    expect(orderRoutes(all, {}, ' 日本 ').single.name, '🇯🇵 日本');
    expect(orderRoutes(all, {}, '火星'), isEmpty);
  });

  testWidgets('picks by the untouched policy name, stars and searches',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final picked = <String>[];
    var tests = 0;
    await tester.pumpWidget(ProviderScope(
        overrides: [groupsProvider.overrideWith(_Groups.new)],
        child: MaterialApp(
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!),
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () => showCloudSheet<void>(
                            context,
                            (_) => RoutePicker(
                                groupName: 'Cloud',
                                onTest: (_) async => tests++,
                                onPick: (name) async => picked.add(name))),
                        child: const Text('open')))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tests, 1);
    expect(find.text('选择线路'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), '美国');
    await tester.pumpAndSettle();
    expect(find.text('香港'), findsNothing);
    await tester.tap(find.byTooltip('收藏，排在前面'));
    await tester.pumpAndSettle();
    expect(
        (await SharedPreferences.getInstance())
            .getStringList('cloud_starred_routes'),
        ['🇺🇸 美国']);
    await tester.tap(find.byType(TripArt));
    await tester.pumpAndSettle();
    expect(picked, ['🇺🇸 美国']);
    expect(find.text('选择线路'), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_glass.dart';

void main() {
  Widget shell(Widget child,
          {bool night = false, double scale = 1}) =>
      MaterialApp(
          theme: cloudTheme(night ? ThemeData.dark() : ThemeData.light()),
          home: Scaffold(
              body: Builder(
                  builder: (context) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(textScaler: TextScaler.linear(scale)),
                      child: child))));
  testWidgets(
    'Desktop controls use both columns only with enough room', (tester)async{
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio=1;
      for(final width in [400.0,740.0,800.0,1160.0]){
        tester.view.physicalSize=Size(width,840);
        await tester.pumpWidget(shell(const CloudHomeLayout(desktop:true,
          connection:Text('主连接'),route:Text('选择地区'),modes:Text('规则模式'),
          intelligent:Text('流媒体'),passport:Text('独享'),notice:Text('通知'),usage:Text('流量')),
          night:width<800,scale:1.4));
        await tester.pumpAndSettle();
        final left=tester.getTopLeft(find.text('主连接'));
        final other=tester.getTopLeft(find.text('流媒体'));
        if(width>=750){
          expect(other.dx,greaterThan(width/2));
          expect(left.dx,lessThan(width/2));
          expect((left.dy-other.dy).abs(),lessThan(24));
        }else{
          expect(other.dy,greaterThan(left.dy));
        }
        expect(tester.takeException(),isNull);
      }
    });
  testWidgets(
    'Glass route separates the speed test, selection and IP actions',
    (tester) async {
      var tests = 0, routes = 0, passes = 0;
      await tester.pumpWidget(
        shell(
          Column(
            children: [
              CloudRouteTile(
                title: '日本 · 东京',
                latency: CloudRouteLatency(delay: 42, onTest: () => tests++),
                onOpen: () => routes++,
              ),
              CloudGlassCard(
                identity: true,
                child: CloudPassLink(onTap: () => passes++),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.image(const AssetImage('assets/images/cloud_orbit.webp')),
        findsOneWidget,
      );
      expect(
        find.image(const AssetImage('assets/images/cloud_pass.webp')),
        findsOneWidget,
      );
      final latency = find.byType(CloudRouteLatency);
      expect(tester.getSize(latency).height, greaterThanOrEqualTo(44));
      await tester.tap(find.text('42 ms'));
      await tester.tapAt(tester.getBottomLeft(latency) + const Offset(20, -4));
      expect(tests, 2);
      expect(routes, 0);
      await tester.tap(find.text('日本 · 东京'));
      await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
      await tester.tap(find.text('独享住宅 IP'));
      expect(routes, 2);
      expect(passes, 1);
      expect(tests, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Latency states, large type and missing routes on a 320px phone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var handled = 0;
      for (final night in [true, false]) {
        for (final (delay, text) in const <(int?, String)>[
          (null, '自动测试中'),
          (0, '测试中'),
          (-1, '超时'),
          (1200, '1200 ms'),
        ]) {
          await tester.pumpWidget(
            shell(
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    CloudRouteTile(
                      title: '日本 · 东京 · 03 超长自动选择线路名称',
                      latency: CloudRouteLatency(delay: delay, onTest: () {}),
                      onOpen: () {},
                    ),
                    CloudRouteTile(
                      empty: true,
                      title: '暂无线路',
                      latency: const Text('前往设置'),
                      onOpen: () => handled++,
                    ),
                    CloudGlassCard(
                      identity: true,
                      child: CloudPassLink(onTap: () {}),
                    ),
                  ],
                ),
              ),
              night: night,
              scale: 2,
            ),
          );
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text(text), findsOneWidget);
          expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
          await tester.tap(find.text('前往设置'));
          expect(tester.takeException(), isNull);
        }
      }
      expect(handled, 8);
    },
  );

  testWidgets('Connection actions, busy guard, pause lengths and resume',
      (tester) async {
    var toggles = 0, pause = 0;
    Widget button({bool active = true, bool busy = false, String? remaining}) =>
        shell(CloudConnection(
            active: active,
            busy: busy,
            status: busy
                ? '正在连接'
                : active
                    ? '已连接'
                    : '未连接',
            time: active ? '01:08:30' : null,
            pauseTime: remaining,
            onToggle: () => toggles++,
            onPause: (n) => pause = n));
    await tester.pumpWidget(button());
    await tester.pumpAndSettle();
    expect(find.text('01:08:30'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停连接'));
    await tester.pumpAndSettle();
    for (final label in ['暂停 5 分钟', '暂停 30 分钟', '暂停 1 小时']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('暂停 30 分钟'));
    await tester.pumpAndSettle();
    expect(pause, 30);
    await tester.pumpWidget(button(active: false, remaining: '29:56'));
    await tester.pumpAndSettle();
    expect(find.text('29:56'), findsOneWidget);
    await tester.tap(find.text('立即恢复'));
    expect(toggles, 1);
    await tester.pumpWidget(button(busy: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('暂停连接'), findsNothing);
    await tester.tap(find.byIcon(Icons.power_settings_new_rounded));
    expect(toggles, 1);
    await tester.pumpWidget(button(active: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键连接'));
    expect(toggles, 2);
    await tester.pumpWidget(button());
    await tester.pumpAndSettle();
    await tester.tap(find.text('断开连接'));
    expect(toggles, 3);
  });
  testWidgets(
      'Small screen, large type, long names, plan details and account actions',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var selected = -1;
    for (final night in [true, false]) {
      await tester.pumpWidget(shell(
          ListView(children: [
            CloudRouteTile(
                title: '日本 东京 03 / 超长自动选择线路名称 · 营业厅网络',
                latency: const Text('68 ms'),
                onOpen: () => selected = 9),
            CloudSegments(
                labels: const ['极速模式', '安全模式'],
                icons: const [Icons.bolt, Icons.shield],
                active: 0,
                onChange: (i) => selected = i),
            CloudSegments(
                labels: const ['周期套餐', '流量包', '独享 IP'],
                active: 0,
                onChange: (i) => selected = i + 2),
          ]),
          night: night,
          scale: 1.6));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('68 ms'));
      expect(selected, 9);
      await tester.tap(find.text('安全模式'));
      expect(selected, 1);
      await tester.tap(find.text('独享 IP'));
      expect(selected, 4);
      await tester.pumpWidget(shell(
          SingleChildScrollView(
              child: CloudPlanTile(
                  name: '年度超长名称套餐',
                  price: '¥1088.00',
                  period: '12 个月',
                  traffic: '200 GB',
                  speed: '最高 100 Mbps',
                  unit: '折合 ¥90.67 / 月',
                  recommended: true,
                  description: const Text('订阅详情'),
                  onOpen: () => selected = 10)),
          scale: 1.4,
          night: night));
      await tester.pumpAndSettle();
      await tester.tap(find.text('套餐说明'));
      await tester.pumpAndSettle();
      expect(find.text('订阅详情'), findsOneWidget);
      await tester.ensureVisible(find.text('选择套餐'));
      await tester.tap(find.text('选择套餐'));
      expect(selected, 10);
      await tester.pumpWidget(shell(
          SingleChildScrollView(
              child: CloudAccountMenu(
                  email: 'very-long-address-for-layout-testing@example.invalid',
                  actions: List.generate(5, (i) => () => selected = i))),
          night: night,
          scale: 1.4));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('高级网络设置'));
      await tester.tap(find.text('高级网络设置'));
      expect(selected, 3);
      await tester.ensureVisible(find.text('登录设备'));
      await tester.tap(find.text('登录设备'));
      expect(selected, 4);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Exit states and missing expiry stay legible on compact screens',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final status in ['未连接', '核对中', '出口不符', '已到期', '待核对', '出口匹配']) {
      await tester.pumpWidget(shell(
          SingleChildScrollView(
              child: Column(children: [
            CloudSurface(
                child: CloudExitSummary(
                    status: status,
                    description: '独享住宅线路 · 20–200 Mbps',
                    matched: status == '出口匹配',
                    alert: status == '出口不符' || status == '已到期')),
            const SizedBox(height: 12),
            const CloudUsage(
                title: '已用流量',
                used: '26.00 GB',
                total: '100 GB',
                validity: null,
                progress: 0.26,
                percentLabel: '26% 已使用',
                refresh: Icon(Icons.refresh)),
          ])),
          night: status == '未连接' || status == '出口匹配',
          scale: 1.5));
      await tester.pumpAndSettle();
      expect(find.text(status), findsOneWidget);
      expect(find.textContaining('0 天'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'Home layout scrolls through usage with large text on a narrow phone',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 610);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(shell(
        CloudHomeLayout(
          connection: CloudConnection(
              active: true,
              busy: false,
              status: '已连接',
              time: '12:34:56',
              pauseTime: null,
              onToggle: () {},
              onPause: (_) {}),
          route: CloudRouteTile(
              title: '东京', latency: const Text('45 ms'), onOpen: () {}),
          modes: CloudSegments(
              labels: const ['极速模式', '安全模式'],
              icons: const [Icons.bolt, Icons.shield],
              active: 1,
              onChange: (_) {}),
          passport: const CloudSurface(
              child: CloudExitSummary(
                  status: '出口匹配',
                  description: '独享 IP',
                  matched: true,
                  alert: false)),
          notice: const SizedBox.shrink(),
          usage: const Text('已用流量'),
        ),
        scale: 1.6));
    await tester.pumpAndSettle();
    expect(find.text('断开连接'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('已用流量'), 160);
    expect(find.text('已用流量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

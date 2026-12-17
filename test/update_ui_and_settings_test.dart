import 'dart:io';

import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:fl_clash/xboard/features/update_check/providers/update_check_provider.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_downloader.dart';
import 'package:fl_clash/xboard/features/update_check/services/update_service.dart';
import 'package:fl_clash/xboard/features/update_check/widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tools/mock_update_server.dart';

void main() {
  late LocalMockUpdateServer server;
  late Directory tempDir;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  setUp(() async {
    server = await LocalMockUpdateServer.start(scenario: 'v2_signed_update');
    tempDir = await Directory.systemTemp.createTemp('cloud_update_ui_');
  });

  tearDown(() async {
    await server.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('关闭自动检查开关时不自动触发检查，但手动检查仍可正常发现更新', () async {
    final service = UpdateService(
      urlsProvider: () async => [server.baseUrl],
      identityProvider: () async => const AppRuntimeIdentity(
        versionName: '2.6.1',
        buildNumber: 2025091115,
        platform: 'windows',
        arch: 'x64',
        channel: UpdateChannel.stable,
        installType: UpdateInstallType.windowsPortable,
      ),
      publicKeyHex: server.publicKeyHex,
      allowLoopbackHttp: true,
    );

    final container = ProviderContainer(
      overrides: [
        updateServiceProvider.overrideWithValue(service),
        updateDownloaderProvider.overrideWithValue(
          UpdateDownloader(allowLoopbackHttp: true),
        ),
        appSettingProvider.overrideWith(
          () => _StaticAppSetting(const AppSettingProps(autoCheckUpdate: false)),
        ),
      ],
    );
    addTearDown(container.dispose);

    // 模拟启动 5 秒后的自动检查入口逻辑（与 application.dart 一致）
    final autoEnabled = container.read(appSettingProvider).autoCheckUpdate;
    if (autoEnabled) {
      await container.read(updateCheckProvider.notifier).checkForUpdates();
    }
    expect(server.requestCount, 0);
    expect(container.read(updateCheckProvider).hasUpdate, isFalse);

    // 手动触发检查更新 -> 即使关闭了自动检查，手动检查仍可用
    await container.read(updateCheckProvider.notifier).checkForUpdates();
    expect(server.requestCount, 1);
    expect(container.read(updateCheckProvider).hasUpdate, isTrue);
    expect(container.read(updateCheckProvider).latestVersion, '2.6.2');
  });

  testWidgets('更新弹窗支持应用内下载校验、连接中提示与点击稍后更新继续使用旧版', (tester) async {
    HttpOverrides.global = null;
    final service = UpdateService(
      urlsProvider: () async => [server.baseUrl],
      identityProvider: () async => const AppRuntimeIdentity(
        versionName: '2.6.1',
        buildNumber: 2025091115,
        platform: 'windows',
        arch: 'x64',
        channel: UpdateChannel.stable,
        installType: UpdateInstallType.windowsPortable,
      ),
      publicKeyHex: server.publicKeyHex,
      allowLoopbackHttp: true,
    );

    final notifier = UpdateCheckNotifier(
      updateService: service,
      downloader: UpdateDownloader(allowLoopbackHttp: true),
      updatesDirProvider: () async => tempDir,
    );
    await tester.runAsync(() => notifier.checkForUpdates());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateCheckProvider.overrideWith((_) => notifier),
        ],
        child: MaterialApp(
          locale: const Locale('zh', 'CN'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.delegate.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => UpdateDialog(
                      state: notifier.state,
                      isConnectedOverride: true,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 打开弹窗
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 验证连接中不强制中断提示、版本信息与通道信息
    expect(find.textContaining('2.6.2'), findsWidgets);
    expect(find.textContaining('下载期间保持不断线'), findsOneWidget);
    expect(find.textContaining('通道：stable'), findsOneWidget);

    // 触发真实本地应用内下载与 SHA-256 校验（在 runAsync 中执行真实回环 I/O）
    await tester.runAsync(() => notifier.downloadVerifiedUpdate());
    await tester.pumpAndSettle();

    // 下载校验完成后出现「安全断开并安装」按钮
    expect(find.text('安全断开并安装'), findsOneWidget);
    expect(notifier.state.downloadPhase, UpdateDownloadPhase.readyToInstall);

    // 用户选择「稍后更新」关闭弹窗，仍可继续使用旧版
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsNothing);
  });
}

class _StaticAppSetting extends AppSetting {
  final AppSettingProps initial;
  _StaticAppSetting(this.initial);

  @override
  AppSettingProps build() => initial;
}

import 'dart:async';
import 'xboard/features/shared/widgets/cloud_whale.dart';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fl_clash/clash/clash.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/mac_updates.dart';
import 'package:fl_clash/common/network_protection.dart';
import 'package:fl_clash/enum/enum.dart' show Mode;
import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/hotkey_manager.dart';
import 'package:fl_clash/manager/manager.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'controller.dart';
import 'pages/pages.dart';
import 'xboard/xboard.dart';
import 'xboard/features/update_check/services/upgrade_review.dart';
import 'xboard/features/update_check/services/upgrade_runtime.dart';
import 'xboard/features/update_check/widgets/upgrade_review_notice.dart';

class Application extends ConsumerStatefulWidget {
  const Application({
    super.key,
  });

  @override
  ConsumerState<Application> createState() => ApplicationState();
}

class ApplicationState extends ConsumerState<Application> {
  Timer? _networkDebounce;
  NetworkRecovery? _recovery;
  Set<ConnectivityResult>? _transport;
  bool _wasOffline = false;
  AppLifecycleListener? _wifiLifecycle;

  void _loginChanged() {
    if (wifiLogin.value) {
      _networkDebounce?.cancel();
      _recovery?.cancel();
      return;
    }
    // Android can validate a captive portal without changing transport.
    // Only recheck an already active session, never start a stopped VPN.
    if (!_wasOffline && mounted && globalState.isStart) _recoverNetwork();
  }

  void _networkChanged(List<ConnectivityResult> results) {
    final next = results.where((r) => r != ConnectivityResult.vpn &&
        r != ConnectivityResult.none).toSet();
    final offline = next.isEmpty && !results.contains(ConnectivityResult.vpn);
    if (Platform.isAndroid) {
      if (offline) {
        wifiLogin.cancel();
      } else {
        wifiLogin.schedule();
      }
    }
    globalState.appController.updateLocalIp();
    globalState.appController.addCheckIpNumDebounce();
    if (offline) {
      LanShare.instance.stop();
      _wasOffline = true;
      _networkDebounce?.cancel();
      _recovery?.cancel();
      return;
    }
    if (next.isEmpty) return;
    final previous = _transport;
    _transport = next;
    final moved = _wasOffline || (previous != null &&
        (next.length != previous.length || !next.containsAll(previous)));
    _wasOffline = false;
    if (!moved) return;
    LanShare.instance.stop();
    _recoverNetwork();
  }

  void _recoverNetwork() {
    _networkDebounce?.cancel();
    _recovery?.cancel();
    final changed = DateTime.now();
    final started = globalState.startTime;
    final profile=ref.read(currentProfileIdProvider);
    final mode=ref.read(patchClashConfigProvider).mode;
    bool current() => mounted && globalState.isStart &&
        globalState.startTime == started && connectionTransition.value == null &&
        vpnPause.value == null && !_wasOffline && !wifiLogin.value &&
        ref.read(currentProfileIdProvider)==profile &&
        ref.read(patchClashConfigProvider).mode==mode;
    if (!current()) return;
    _networkDebounce = Timer(const Duration(milliseconds: 450), () {
      late NetworkRecovery job;
      job = NetworkRecovery(
        active: current,
        refresh: () => clashCore.refreshNetwork(changed, () => current() && identical(_recovery, job)),
        verify: () async {
          if (mode==Mode.direct) return true;
          // Unknown Android validation alone does not rule out a working tunnel.
          if (Platform.isAndroid && await wifiLogin.check() == true) {
            return false;
          }
          if (!current() || !identical(_recovery,job)) return false;
          final group=mode==Mode.global?'GLOBAL':'Cloud';
          final nodes=ref.read(groupsProvider);
          if (!nodes.any((g)=>g.name=='Cloud')) return true;
          if (!nodes.any((g)=>g.name==group)) return false;
          final active=nodes.firstWhere((g)=>g.name==group).now;
          if (active=='DIRECT') return true;
          if (active=='REJECT' || active=='REJECT-DROP') return false;
          final result=await clashCore.getDelay('https://www.gstatic.com/generate_204',group)
              .timeout(const Duration(seconds:6));
          return result.name==group && (result.value??-1)>0;
        },
        onFailure: () => globalState.showNotifier('网络切换后暂时无法恢复，请检查 Wi-Fi 登录状态，或换一个入口。'),
      );
      _recovery = job;
      unawaited(job.changed());
    });
  }

  Timer? _autoUpdateGroupTaskTimer;
  Timer? _autoUpdateProfilesTaskTimer;

  final _pageTransitionsTheme = const PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: CommonPageTransitionsBuilder(),
      TargetPlatform.windows: CommonPageTransitionsBuilder(),
      TargetPlatform.linux: CommonPageTransitionsBuilder(),
      TargetPlatform.macOS: CommonPageTransitionsBuilder(),
    },
  );

  ColorScheme _getAppColorScheme({
    required Brightness brightness,
    int? primaryColor,
  }) {
    return ref.read(genColorSchemeProvider(brightness));
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      wifiLogin.addListener(_loginChanged);
      _wifiLifecycle = AppLifecycleListener(onResume: wifiLogin.schedule);
      wifiLogin.schedule();
    }
    _autoUpdateGroupTask();
    _autoUpdateProfilesTask();
    globalState.appController = AppController(context, ref);
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
      final currentContext = globalState.navigatorKey.currentContext;
      if (currentContext != null) {
        globalState.appController = AppController(currentContext, ref);
      }
      await globalState.appController.init();
      
      // 使用新的域名服务架构，简化认证检查
      _performQuickAuthWithDomainService();
      
      // 启动后检查更新
      _checkForUpdates();
      
    });
  }

  /// 使用新域名服务架构进行快速认证检查
  void _performQuickAuthWithDomainService() {
    // SDK 在启动时已选好面板。这里不再先发一轮不参与登录的测速请求。
    Future.microtask(() async {
      if (!mounted) return;
      try {
        await ref.read(xboardUserProvider.notifier).quickAuth();
      } catch (_) {
        debugPrint('[Application] 快速认证失败，保留登录入口');
      } finally {
        if (mounted) setState(() {});
      }
      if (!mounted || !upgradeGate.needsReview) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !upgradeGate.needsReview || upgradeGate.checking) return;
      final verified = await globalState.appController.reviewUpgrade();
      if (verified && mounted && ref.read(appSettingProvider).autoRun) {
        await globalState.appController.updateStatus(true);
      }
    });
  }

  /// 检查应用更新
  void _checkForUpdates() {
    if (Platform.isMacOS) {
      macUpdates.bind(
        connected: () =>
            globalState.startTime != null ||
            ref.read(runTimeProvider.notifier).isStart ||
            clashService?.isStarting == true,
        snapshot: (version, build) async {
          if (!mounted || upgradeGate.blocked) throw StateError('Review pending');
          final package = globalState.packageInfo;
          final currentBuild = int.tryParse(package.buildNumber) ?? 0;
          if (build <= currentBuild) throw StateError('Invalid target build');
          final snapshot = await runtimeUpgradeReview(ref).capture(
            fromVersion: package.version, fromBuild: currentBuild,
            targetVersion: version, targetBuild: build,
          );
          await PostUpgradeVerifier.savePendingSnapshot(snapshot);
        },
        save: () async {
          if (!await preferences.saveConfig(globalState.config)) {
            throw StateError('Unable to persist settings');
          }
        },
        networkReady: () async {
          final proxyOff = await macProxyWrites.settled;
          final dnsRestored = await macDnsWrites.settled;
          if (!proxyOff && await proxy?.stopProxy() != true) return false;
          if (!dnsRestored && !await system.setMacOSDns(true)) return false;
          return true;
        },
        shutdown: () async {
          await clashService!.finishMacSession();
        },
      );
      ref.listenManual<bool>(
        appSettingProvider.select((state) => state.autoCheckUpdate),
        (_, enabled) => macUpdates.configure(enabled),
        fireImmediately: true,
      );
      return;
    }
    // 延迟5秒后检查更新，确保应用完全启动
    Future.delayed(const Duration(seconds: 5), () async {
      try {
        if (!mounted || upgradeGate.blocked ||
            !ref.read(appSettingProvider).autoCheckUpdate) {
          return;
        }
        if (!UpdateService.hasUpdateSource) return;
        debugPrint('[Application] 开始自动检查更新...');
        final updateNotifier = ref.read(updateCheckProvider.notifier);
        await updateNotifier.checkForUpdates();
        if (!mounted) return;
        
        // 检查是否有更新
        final updateState = ref.read(updateCheckProvider);
        if (updateState.hasUpdate) {
          final currentContext = globalState.navigatorKey.currentContext;
          if (currentContext != null && currentContext.mounted) {
            debugPrint('[Application] 发现新版本，显示更新弹窗');
            // 显示更新弹窗
            showDialog(
              context: currentContext,
              barrierDismissible: !updateState.forceUpdate, // 强制更新时不能取消
              builder: (context) => UpdateDialog(state: updateState),
            );
          }
        } else if (updateState.error != null) {
          debugPrint('[Application] 自动更新检查失败，忽略错误: ${updateState.error}');
          // 自动检查失败时静默处理，不打扰用户
        } else {
          debugPrint('[Application] 已是最新版本');
        }
      } catch (e) {
        debugPrint('[Application] 自动更新检查异常: $e');
        // 自动检查异常时静默处理，不影响应用正常使用
      }
    });
  }

  _autoUpdateGroupTask() {
    _autoUpdateGroupTaskTimer = Timer(const Duration(milliseconds: 20000), () {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        globalState.appController.updateGroupsDebounce();
        _autoUpdateGroupTask();
      });
    });
  }

  _autoUpdateProfilesTask() {
    _autoUpdateProfilesTaskTimer = Timer(const Duration(minutes: 20), () async {
      await globalState.appController.autoUpdateProfiles();
      _autoUpdateProfilesTask();
    });
  }

  _buildPlatformState(Widget child) {
    if (system.isDesktop) {
      return WindowManager(
        child: TrayManager(
          child: HotKeyManager(
            child: ProxyManager(
              child: child,
            ),
          ),
        ),
      );
    }
    return AndroidManager(
      child: TileManager(
        child: child,
      ),
    );
  }

  _buildState(Widget child) {
    return AppStateManager(
      child: ClashManager(
        child: ConnectivityManager(
          onConnectivityChanged: _networkChanged,
          child: child,
        ),
      ),
    );
  }

  _buildPlatformApp(Widget child) {
    if (system.isDesktop) {
      return WindowHeaderContainer(
        child: child,
      );
    }
    return VpnManager(
      child: child,
    );
  }

  _buildApp(Widget child) {
    return MessageManager(
      child: ThemeManager(
        child: child,
      ),
    );
  }

  @override
  Widget build(context) {
    return _buildPlatformState(
      _buildState(
        Consumer(
          builder: (_, ref, child) {
            final locale =
                ref.watch(appSettingProvider.select((state) => state.locale));
            final themeProps = ref.watch(themeSettingProvider);
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              navigatorKey: globalState.navigatorKey,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate
              ],
              builder: (_, child) {
                return AppEnvManager(
                  child: _buildPlatformApp(
                    UpgradeReviewNotice(child: _buildApp(child!)),
                  ),
                );
              },
              scrollBehavior: BaseScrollBehavior(),
              title: appName,
              locale: utils.getLocaleForString(locale),
              supportedLocales: AppLocalizations.delegate.supportedLocales,
              themeMode: themeProps.themeMode,
              theme: ThemeData(
                useMaterial3: true,
                pageTransitionsTheme: _pageTransitionsTheme,
                colorScheme: _getAppColorScheme(
                  brightness: Brightness.light,
                  primaryColor: themeProps.primaryColor,
                ),
              ),
              darkTheme: ThemeData(
                useMaterial3: true,
                pageTransitionsTheme: _pageTransitionsTheme,
                colorScheme: _getAppColorScheme(
                  brightness: Brightness.dark,
                  primaryColor: themeProps.primaryColor,
                ).toPureBlack(themeProps.pureBlack),
              ),
              home: child,
            );
          },
          child: const _AppHomeRouter(),
        ),
      ),
    );
  }

  @override
  Future<void> dispose() async {
    _wifiLifecycle?.dispose();
    wifiLogin.removeListener(_loginChanged);
    wifiLogin.cancel();
    LanShare.instance.stop();
    _networkDebounce?.cancel();
    _recovery?.cancel();
    if (Platform.isMacOS) {
      macUpdates.dispose();
      if (macUpdates.preparing) {
        _autoUpdateGroupTaskTimer?.cancel();
        _autoUpdateProfilesTaskTimer?.cancel();
        super.dispose();
        return;
      }
    }
    try {
        _autoUpdateGroupTaskTimer?.cancel();
      _autoUpdateProfilesTaskTimer?.cancel();
      
      // 释放XBoard SDK资源
      try {
        XBoardSDK.dispose();
      // ignore: empty_catches
      } catch (e) {
      }
      
      await clashCore.destroy();
      await globalState.appController.savePreferences();
      await globalState.appController.handleExit();
      
    // ignore: empty_catches
    } catch (e) {
    }
    
    super.dispose();
  }
}

/// 应用主页面路由器 - 根据认证状态自动选择页面
class _AppHomeRouter extends ConsumerStatefulWidget {
  const _AppHomeRouter();
  
  @override
  ConsumerState<_AppHomeRouter> createState() => _AppHomeRouterState();
}

class _AppHomeRouterState extends ConsumerState<_AppHomeRouter> {
  @override
  Widget build(BuildContext context) {
    final userState = ref.watch(xboardUserProvider);
    
    debugPrint('[_AppHomeRouter] build called. isAuthenticated: ${userState.isAuthenticated}, isInitialized: ${userState.isInitialized}');
    
    if (userState.isAuthenticated) {
      debugPrint('[_AppHomeRouter] 状态: 已认证，跳转到主页面');
      return const HomePage();
    } else if (userState.isInitialized) {
      debugPrint('[_AppHomeRouter] 状态: 未认证但已初始化，显示登录页面');
      return const LoginPage();
    } else {
      debugPrint('[_AppHomeRouter] 状态: 初始化中，显示加载页面');
      return Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 380),
              child: CloudWhale(),
            ),
          ),
        ),
      );
    }
  }
}

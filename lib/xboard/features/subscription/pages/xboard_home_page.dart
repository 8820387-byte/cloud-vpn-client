import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'dart:async';
import 'dart:io';
import 'package:fl_clash/views/config/protection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/features/shared/shared.dart';
import 'package:fl_clash/xboard/features/latency/services/auto_latency_service.dart';
import 'package:fl_clash/xboard/features/subscription/services/subscription_status_checker.dart';
import '../widgets/ip_passport.dart';
import '../widgets/smart_routes.dart';
import '../widgets/quick_controls.dart';
import '../widgets/network_check.dart';
import 'package:fl_clash/xboard/features/auth/pages/login_page.dart';
import 'package:fl_clash/xboard/features/online_support/pages/online_support_page.dart';
import '../widgets/subscription_usage_card.dart';
import '../widgets/xboard_connect_button.dart';

class XBoardHomePage extends ConsumerStatefulWidget {
  const XBoardHomePage({super.key});
  @override
  ConsumerState<XBoardHomePage> createState() => _XBoardHomePageState();
}

class _XBoardHomePageState extends ConsumerState<XBoardHomePage>
    with PageMixin {
  @override
  Widget? get leading => const CloudBrand();
  @override
  List<Widget> get actions => [
        IconButton(
            tooltip: '网络体检',
            icon: const Icon(Icons.monitor_heart_outlined),
            onPressed: () => showDialog(
                context: context, builder: (_) => const NetworkCheck())),
        IconButton(
            tooltip: '在线客服',
            icon: const Icon(Icons.headset_mic_outlined),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const OnlineSupportPage()))),
        const SizedBox(width: 8),
      ];

  bool _hasInitialized = false;
  bool _hasStartedLatencyTesting = false;
  @override
  void initState() {
    super.initState();
    ref.listenManual(isCurrentPageProvider(PageLabel.xboard), (_, current) {
      if (current) initPageState();
    }, fireImmediately: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasInitialized) return;
      _hasInitialized = true;
      final userState = ref.read(xboardUserProvider);
      if (userState.isAuthenticated) {
        // A refresh can keep the same profile ID. Restore the authenticated
        // user's cached file even when there is no provider change event.
        final profile = ref.read(currentProfileProvider);
        if (profile != null &&
            profile.url.isNotEmpty &&
            profile.url == userState.subscriptionInfo?.subscribeUrl &&
            ref.read(currentGroupsStateProvider).value.isEmpty) {
          globalState.appController.applyProfileDebounce(silence: true);
        }
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted) {
            subscriptionStatusChecker.checkSubscriptionStatusOnStartup(
                context, ref);
          }
        });
      }
      autoLatencyService.initialize(ref);
      _waitForGroupsAndStartTesting();
    });
    ref.listenManual(xboardUserProvider, (previous, next) {
      if (next.errorMessage == 'TOKEN_EXPIRED') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showTokenExpiredDialog();
        });
      }
    });
    ref.listenManual(currentProfileProvider, (previous, next) {
      if (previous?.label != next?.label && previous != null) {
        Future.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) {
            autoLatencyService.testCurrentNode(forceTest: true);
          }
        });
      }
    });
    ref.listenManual(groupsProvider, (previous, next) {
      if ((previous?.isEmpty ?? true) &&
          next.isNotEmpty &&
          !_hasStartedLatencyTesting) {
        _hasStartedLatencyTesting = true;
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) {
            _performInitialLatencyTest();
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => CloudHomeLayout(
      connection: Platform.isAndroid
          ? const Column(children: [WifiLoginNotice(), XBoardConnectButton()])
          : const XBoardConnectButton(),
      route: const NodeSelectorBar(),
      intelligent: const SmartRoutes(),
      desktop: Platform.isMacOS || Platform.isWindows,
      modes: const XBoardOutboundMode(),
      passport: const IpPassport(),
      notice: const Column(children:[QuickControls(),NoticeBanner()]),
      usage: _buildUsageSection());

  Widget _buildUsageSection() {
    return Consumer(
      builder: (context, ref, child) {
        final userInfo = ref.userInfo;
        final subscriptionInfo = ref.subscriptionInfo;
        final currentProfile = ref.watch(currentProfileProvider);
        return SubscriptionUsageCard(
          subscriptionInfo: subscriptionInfo,
          userInfo: userInfo,
          profileSubscriptionInfo: currentProfile?.subscriptionInfo,
        );
      },
    );
  }

  void _showTokenExpiredDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(appLocalizations.xboardTokenExpiredTitle),
        content: Text(appLocalizations.xboardTokenExpiredContent),
        actions: [
          TextButton(
            onPressed: () async {
              final navigator = Navigator.of(context);
              final userNotifier = ref.read(xboardUserProvider.notifier);
              navigator.pop();
              if (!mounted) return;
              userNotifier.clearTokenExpiredError();
              await userNotifier.handleTokenExpired();
              if (!mounted) return;
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (context) => const LoginPage(),
                ),
                (route) => false, // 清除所有路由
              );
            },
            child: Text(appLocalizations.xboardRelogin),
          ),
        ],
      ),
    );
  }

  void _waitForGroupsAndStartTesting() {
    if (_hasStartedLatencyTesting) {
      return;
    }
    Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      try {
        final groups = ref.read(groupsProvider);
        if (groups.isNotEmpty && !_hasStartedLatencyTesting) {
          timer.cancel();
          _hasStartedLatencyTesting = true;
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted) {
              _performInitialLatencyTest();
            }
          });
        }
      } catch (_) {
        // 等待下次轮询，启动时核心可能仍在加载分组。
      }
    });
  }

  void _performInitialLatencyTest() {
    if (!mounted) return;
    autoLatencyService.testCurrentNode();
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) {
        final userState = ref.read(xboardUserProvider);
        if (userState.isAuthenticated) {
          autoLatencyService.testCurrentGroupNodes();
        }
      }
    });
  }
}

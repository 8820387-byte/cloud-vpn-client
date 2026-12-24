import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:flutter/material.dart';
import '../../subscription/widgets/subscription_usage_card.dart';
import 'package:fl_clash/views/config/protection.dart';
import 'package:fl_clash/views/config/wifi_share_page.dart';
import '../../auth/providers/xboard_user_provider.dart';
import '../../online_support/pages/online_support_page.dart';
import '../../s5/s5_page.dart';
import '../../s5/personal_s5_page.dart';
import '../../sessions/session_page.dart';
import 'package:fl_clash/views/config/site_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/features/invite/widgets/user_menu_widget.dart';

import '../referral_card.dart';

class InvitePage extends ConsumerStatefulWidget {
  const InvitePage({super.key});

  @override
  ConsumerState<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends ConsumerState<InvitePage> with PageMixin {
  GlobalKey<ReferralCardState> _rewards = GlobalKey<ReferralCardState>();
  @override
  List<Widget> get actions {
    return [
      const UserMenuWidget(),
    ];
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      isCurrentPageProvider(PageLabel.invite),
      (prev, next) {
        if (prev != next && next == true) {
          initPageState();
        }
      },
      fireImmediately: true,
    );

    ref.listenManual(xboardUserProvider.select((s) => s.email),
        (before, after) {
      if (before != after && mounted) {
        setState(() => _rewards = GlobalKey<ReferralCardState>());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final quota =
        ref.watch(currentProfileProvider.select((p) => p?.subscriptionInfo));
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          await _rewards.currentState?.refresh();
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CloudAccountMenu(
                          email: ref.watch(
                                  xboardUserProvider.select((s) => s.email)) ??
                              '跃连 VPN',
                          actions: [
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const S5Page())),
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const SiteRoutesPage())),
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const OnlineSupportPage())),
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const ProtectionPage())),
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const SessionPage())),
                            () => Navigator.push(context,
                                MaterialPageRoute(builder: (_) => const PersonalS5Page())),
                            () => Navigator.push(context,
                                MaterialPageRoute(builder: (_) => const WifiSharePage())),
                            () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => Scaffold(
                                        appBar:
                                            AppBar(title: const Text('设置')),
                                        body: const SafeArea(
                                            child: ToolsView())))),
                          ]),
                      const SizedBox(height: 16),
                      if (quota != null && quota.total > 0) ...[
                        SubscriptionUsageCard(
                            profileSubscriptionInfo: quota,
                            userInfo: ref.userInfo,
                            subscriptionInfo: ref.subscriptionInfo),
                        const SizedBox(height: 16),
                      ],
                      ReferralCard(key: _rewards),
                    ],
                  ))),
        ),
      ),
    );
  }
}

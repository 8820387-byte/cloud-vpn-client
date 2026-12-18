import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:flutter/material.dart';
import '../../subscription/widgets/subscription_usage_card.dart';
import 'package:fl_clash/views/config/protection.dart';
import '../../auth/providers/xboard_user_provider.dart';
import '../../online_support/pages/online_support_page.dart';
import '../../s5/s5_page.dart';
import '../../sessions/session_page.dart';
import 'package:fl_clash/views/config/site_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/features/invite/providers/invite_provider.dart';
import 'package:fl_clash/xboard/features/invite/widgets/user_menu_widget.dart';
import 'package:fl_clash/xboard/features/invite/widgets/error_card.dart';
import 'package:fl_clash/xboard/features/invite/widgets/invite_rules_card.dart';
import 'package:fl_clash/xboard/features/invite/widgets/invite_qr_card.dart';
import 'package:fl_clash/xboard/features/invite/widgets/invite_stats_card.dart';
import 'package:fl_clash/xboard/features/invite/widgets/wallet_details_card.dart';
import 'package:fl_clash/xboard/features/invite/widgets/commission_history_card.dart';

class InvitePage extends ConsumerStatefulWidget {
  const InvitePage({super.key});

  @override
  ConsumerState<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends ConsumerState<InvitePage> with PageMixin {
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

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await ref.read(inviteProvider.notifier).refresh();
      if (!mounted) return;
      final inviteState = ref.read(inviteProvider);
      if (!inviteState.hasInviteData || inviteState.inviteData!.codes.isEmpty) {
        await ref.read(inviteProvider.notifier).generateInviteCode();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final quota =
        ref.watch(currentProfileProvider.select((p) => p?.subscriptionInfo));
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => ref.read(inviteProvider.notifier).refresh(),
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
                              'Cloud',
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
                                context, MaterialPageRoute(builder: (_) => const SessionPage())),
                          ]),
                      const SizedBox(height: 16),
                      if (quota != null && quota.total > 0) ...[
                        SubscriptionUsageCard(
                            profileSubscriptionInfo: quota,
                            userInfo: ref.userInfo,
                            subscriptionInfo: ref.subscriptionInfo),
                        const SizedBox(height: 16),
                      ],
                      const ErrorCard(),
                      const Card(
                          child: ExpansionTile(
                              leading: Icon(Icons.card_giftcard_rounded),
                              title: Text('邀请好友与奖励'),
                              childrenPadding:
                                  EdgeInsets.fromLTRB(12, 0, 12, 15),
                              children: [
                            InviteRulesCard(),
                            SizedBox(height: 16),
                            InviteQrCard(),
                            SizedBox(height: 16),
                            InviteStatsCard(),
                            SizedBox(height: 16),
                            WalletDetailsCard(),
                            SizedBox(height: 16),
                            CommissionHistoryCard(),
                          ])),
                    ],
                  ))),
        ),
      ),
    );
  }
}

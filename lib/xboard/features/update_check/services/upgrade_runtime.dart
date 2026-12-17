import 'package:fl_clash/clash/clash.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/xboard_user_provider.dart';
import '../../s5/s5_guard_panel.dart';
import '../../s5/s5_service.dart';
import 'upgrade_review.dart';

UpgradeReview runtimeUpgradeReview(WidgetRef ref) => UpgradeReview(
      route: () {
        final user = ref.read(xboardUserProvider);
        final profile = ref.read(currentProfileProvider);
        final mode = ref.read(patchClashConfigProvider).mode;
        return (
          account: user.isAuthenticated ? user.email : null,
          subscription: profile?.url,
          profileId: profile?.id,
          mode: mode,
          selection: profile?.selectedMap[activeSelector(mode)],
          validSubscription: validS5Subscription(user, profile),
        );
      },
      groups: () =>
          clashCore.getProxiesGroups().timeout(const Duration(seconds: 5)),
      orders: () async {
        final api = S5Service();
        try {
          return await api.orders().timeout(const Duration(seconds: 14));
        } finally {
          api.dispose();
        }
      },
      probe: (order, group) => clashCore.verifyS5Exit(
        groupName: group,
        expectedIp: order.exitIp,
        entries: order.guard!.entries.keys,
      ),
    );

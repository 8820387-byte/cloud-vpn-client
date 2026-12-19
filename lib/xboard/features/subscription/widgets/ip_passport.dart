import 'package:fl_clash/state.dart';
import '../../shared/widgets/cloud_glass.dart';
import '../../shared/widgets/cloud_design.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/xboard_user_provider.dart';
import '../../s5/s5_models.dart';
import '../../s5/s5_page.dart';
import '../../s5/s5_service.dart';
import '../../s5/visible_orders.dart';

final _orders = FutureProvider.autoDispose<List<S5Order>>((ref) async {
  final user = ref.watch(
    xboardUserProvider.select((s) => (s.isAuthenticated, s.email)),
  );
  if (!user.$1) return [];
  final api = S5Service();
  ref.onDispose(api.dispose);
  return api.orders();
});

class IpPassport extends ConsumerWidget {
  const IpPassport({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(isCurrentPageProvider(PageLabel.xboard), (_, current) {
      if (current) ref.invalidate(_orders);
    });
    final orders = ref.watch(_orders);
    final active = ref.watch(runTimeProvider.select((value) => value != null));
    Future<void> open(bool shop) async {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => S5Page(showPlans: shop)),
      );
      if (context.mounted) ref.invalidate(_orders);
    }

    return CloudGlassCard(
      identity: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          orders.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => ListTile(
              title: const Text('独享住宅 IP · 订单暂不可用'),
              onTap: () => open(false),
              trailing: IconButton(
                tooltip: '重试',
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.invalidate(_orders),
              ),
            ),
            data: (all) => VisibleOrders(
              orders: all,
              builder: (context, items) {
                if (items.isEmpty) {
                  return CloudPassLink(onTap: () => open(true));
                }
                return ValueListenableBuilder(
                  valueListenable: detectionState.state,
                  builder: (_, state, __) {
                    final ip = state.ipInfo?.ip;
                    final item = items.firstWhere(
                      (o) => o.active && o.exitIp == ip,
                      orElse: () => items.firstWhere(
                        (o) => o.active,
                        orElse: () => items.first,
                      ),
                    );
                    final match =
                        active &&
                        !state.isTesting &&
                        item.active &&
                        item.exitIp.isNotEmpty &&
                        ip != null &&
                        ip == item.exitIp;
                    final status = !item.active
                        ? item.state
                        : !active
                        ? '未连接'
                        : state.isTesting
                        ? '核对中'
                        : match
                        ? '出口匹配'
                        : ip != null && item.exitIp.isNotEmpty
                        ? '出口不符'
                        : '待核对';
                    return InkWell(
                      onTap: () => open(false),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CloudExitSummary(
                              status: status,
                              matched: match,
                              alert: status == '出口不符',
                              description: [
                                item.title,
                                item.bandwidth,
                              ].where((s) => s.isNotEmpty).join(' · '),
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '最近检测  ${ip ?? (state.isTesting ? "检测中…" : "点击刷新")}',
                                  ),
                                ),
                                if (ip != null)
                                  IconButton(
                                    tooltip: '复制实测 IP',
                                    icon: const Icon(
                                      Icons.copy_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: ip),
                                      );
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text('已复制出口 IP'),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                IconButton(
                                  tooltip: '刷新出口',
                                  onPressed: state.isTesting
                                      ? null
                                      : detectionState.startCheck,
                                  icon: const Icon(Icons.refresh),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

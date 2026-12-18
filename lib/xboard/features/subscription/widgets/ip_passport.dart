import '../../shared/widgets/cloud_glass.dart';
import '../../shared/widgets/cloud_design.dart';
import 'package:fl_clash/clash/dedicated_route.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/xboard_user_provider.dart';
import '../../s5/s5_models.dart';
import '../../s5/s5_page.dart';
import '../../s5/s5_service.dart';

final _orders = FutureProvider.autoDispose<List<S5Order>>((ref) async {
  final user =
      ref.watch(xboardUserProvider.select((s) => (s.isAuthenticated, s.email)));
  if (!user.$1) return [];
  final api = S5Service();
  ref.onDispose(api.dispose);
  return api.orders();
});

bool renewalWindow(DateTime? expiry, DateTime now) {
  if (expiry == null) return false;
  final remaining = expiry.difference(now);
  return remaining <= const Duration(days: 7) &&
      remaining > const Duration(hours: -48);
}

class IpPassport extends ConsumerWidget {
  const IpPassport({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(isCurrentPageProvider(PageLabel.xboard), (_, current) {
      if (current) ref.invalidate(_orders);
    });
    final orders = ref.watch(_orders);
    final groups = ref.watch(groupsProvider);
    final active = ref.watch(runTimeProvider.select((value) => value != null));
    final target = dedicatedTarget(groups);
    final global = ref
        .watch(patchClashConfigProvider.select((c) => c.mode == Mode.global));
    final selected = target != null && dedicatedSelected(groups, target);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Future<void> open(bool shop) async {
      await Navigator.push(
          context, MaterialPageRoute(builder: (_) => S5Page(showPlans: shop)));
      if (context.mounted) ref.invalidate(_orders);
    }

    return CloudGlassCard(
        identity: true,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (target != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(selected ? '已选择独享线路' : '独享线路未锁定',
                      style: theme.textTheme.titleSmall),
                  if (!selected || !global)
                    FilledButton.icon(
                      icon: const Icon(Icons.lock_outline, size: 18),
                      label: Text(selected ? '锁定独享线路' : '切回独享 IP'),
                      onPressed: () => globalState.appController
                          .changeMode(Mode.global, dedicated: target),
                    ),
                ],
              ),
            ),
          orders.when(
              loading: () => const LinearProgressIndicator(),
              error: (_, __) => ListTile(
                  title: const Text('独享住宅 IP · 订单暂不可用'),
                  onTap: () => open(false),
                  trailing: IconButton(
                      tooltip: '重试',
                      icon: const Icon(Icons.refresh),
                      onPressed: () => ref.invalidate(_orders))),
              data: (items) {
                if (items.isEmpty) {
                  return CloudPassLink(onTap: () => open(true));
                }
                return ValueListenableBuilder(
                    valueListenable: detectionState.state,
                    builder: (_, state, __) {
                      final ip = state.ipInfo?.ip;
                      final item = items.firstWhere(
                          (o) => o.active && o.exitIp == ip,
                          orElse: () => items.firstWhere((o) => o.active,
                              orElse: () => items.first));
                      final now = DateTime.now();
                      final due = items
                          .where((o) =>
                              (o.state == '已开通' ||
                                  o.state == '已到期' ||
                                  o.state == '已过期') &&
                              renewalWindow(o.expires, now))
                          .toList()
                        ..sort((a, b) => a.expires!.compareTo(b.expires!));
                      final renewal = due.firstOrNull;
                      final match = active &&
                          !state.isTesting &&
                          item.active &&
                          item.exitIp.isNotEmpty &&
                          ip != null &&
                          ip == item.exitIp;
                      final status = item.expired
                          ? '已到期'
                          : !item.active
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
                                        alert: item.expired || status == '出口不符',
                                        description: [
                                          item.title,
                                          item.bandwidth
                                        ]
                                            .where((s) => s.isNotEmpty)
                                            .join(' · ')),
                                    Row(children: [
                                      Expanded(
                                          child: Text(
                                              '最近检测  ${ip ?? (state.isTesting ? "检测中…" : "点击刷新")}')),
                                      if (ip != null)
                                        IconButton(
                                            tooltip: '复制实测 IP',
                                            icon: const Icon(
                                                Icons.copy_outlined,
                                                size: 18),
                                            onPressed: () async {
                                              await Clipboard.setData(
                                                  ClipboardData(text: ip));
                                              if (context.mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                        const SnackBar(
                                                            content: Text(
                                                                '已复制出口 IP')));
                                              }
                                            }),
                                      IconButton(
                                          tooltip: '刷新出口',
                                          onPressed: state.isTesting
                                              ? null
                                              : detectionState.startCheck,
                                          icon: const Icon(Icons.refresh)),
                                    ]),
                                    if (renewal != null)
                                      Container(
                                          padding: const EdgeInsets.fromLTRB(
                                              12, 6, 4, 6),
                                          decoration: BoxDecoration(
                                              color: colors.tertiaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(12)),
                                          child: Row(children: [
                                            Expanded(
                                                child: Text(
                                                    '${renewal.expired ? "独享已到期" : "独享临期"} · ${renewal.title}\n到期后 48 小时内续费可保留原固定 IP，逾期释放。',
                                                    style: TextStyle(
                                                        color: colors
                                                            .onTertiaryContainer))),
                                            TextButton(
                                                onPressed: () => open(true),
                                                child: const Text('立即续费')),
                                          ])),
                                  ])));
                    });
              }),
        ]));
  }
}

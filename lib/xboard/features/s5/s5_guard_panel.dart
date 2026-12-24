import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group;
import 'package:fl_clash/models/profile.dart' show Profile;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/models/auth_state.dart';
import '../auth/providers/xboard_user_provider.dart';
import '../subscription/services/subscription_status_service.dart';
import 's5_models.dart';

bool validS5Subscription(UserAuthState user, Profile? profile) =>
    user.isAuthenticated &&
    profile != null &&
    !profile.isUpdating &&
    profile.url.isNotEmpty &&
    user.subscriptionInfo?.subscribeUrl == profile.url &&
    SubscriptionStatusService()
            .checkSubscriptionStatus(
                userState: user,
                profileSubscriptionInfo: profile.subscriptionInfo)
            .type ==
        SubscriptionStatusType.valid;

class S5GuardPanel extends ConsumerStatefulWidget {
  final S5Order order;
  final Future<List<S5Order>> Function() loadOrders;
  final VoidCallback refresh;

  const S5GuardPanel(
      {super.key,
      required this.order,
      required this.loadOrders,
      required this.refresh});

  @override
  ConsumerState<S5GuardPanel> createState() => _S5GuardPanelState();
}

class _S5GuardPanelState extends ConsumerState<S5GuardPanel> {
  bool busy = false;
  Timer? expiry;
  late S5Order order = widget.order;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  void _scheduleExpiry() {
    expiry?.cancel();
    final until = order.guard?.validUntil;
    if (until != null && until.isAfter(DateTime.now())) {
      expiry = Timer(
          until.difference(DateTime.now()) + const Duration(milliseconds: 1),
          () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    expiry?.cancel();
    super.dispose();
  }

  void _notify(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _select(Profile profile, String name) async {
    if (busy || !order.canAccelerate) return;
    setState(() => busy = true);
    try {
      final rows = await widget.loadOrders();
      if (!mounted) return;
      final same = rows.where((row) => row.id == order.id);
      if (same.length != 1 || !order.matchesRefresh(same.single)) {
        _notify('订单或可用入口已变化，请更新订阅后重试。');
        widget.refresh();
        return;
      }
      final fresh = same.single;
      setState(() => order = fresh);
      _scheduleExpiry();
      bool stillValid(List<Group> groups) {
        if (!mounted || !fresh.canAccelerate) return false;
        final current = ref.read(currentProfileProvider);
        return current?.id == profile.id &&
            current?.url == profile.url &&
            ref.read(patchClashConfigProvider).mode == Mode.global &&
            validS5Subscription(ref.read(xboardUserProvider), current) &&
            fresh.guard!.match(groups, DateTime.now())?.name == name;
      }

      if (!stillValid(ref.read(groupsProvider))) {
        _notify('当前订阅或代理组已变化，请刷新后重试。');
        return;
      }
      final ok = await globalState.appController.selectS5Group(
          profileId: profile.id, proxyName: name, stillValid: stillValid);
      _notify(ok ? '已选用独享住宅 IP，仅影响新连接。已有应用请重连。' : '未能确认选组结果，请检查当前代理。');
    } catch (_) {
      _notify('暂时无法确认独享住宅 IP 状态，请刷新订单。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final user = ref.watch(xboardUserProvider);
    final global = ref.watch(patchClashConfigProvider.select((s) => s.mode)) ==
        Mode.global;
    final groups = ref.watch(groupsProvider);
    final guard = order.guard!;
    final valid = guard.verifiedAt(DateTime.now()) && order.active;
    final group =
        order.canAccelerate ? guard.match(groups, DateTime.now()) : null;
    final selected = group != null &&
        groups.firstWhere((g) => g.name == 'GLOBAL').now == group.name;
    final warning = switch (guard.state) {
      'blocked' => '出口校验未通过，请暂停使用并联系客服。',
      'checking' => '正在校验出口，稍后请刷新订单。',
      'verified' when !valid => '校验已过期或设备时间异常，请刷新订单。',
      'verified' when guard.entries.length == 1 => '目前仅有一个入口通过校验，暂不支持自动切换。',
      'verified' when !order.canAccelerate => '订单信息不完整，请刷新订单。',
      'verified' when !validS5Subscription(user, profile) => '请先更新并启用当前账号的订阅。',
      'verified' when !global => '请先切换到安全模式，再选用独享住宅 IP。',
      'verified' when group == null => '订阅与已验证入口不一致，请更新订阅。',
      'verified' => null,
      _ => '暂时无法确认出口，请刷新订单。',
    };
    final ready = warning == null && group != null;
    final entry = ready ? guard.entries[group.now] : null;
    final colors = Theme.of(context).colorScheme;
    return Container(
        margin: const EdgeInsets.symmetric(vertical: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: colors.surfaceContainerHighest),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(valid ? Icons.verified_outlined : Icons.info_outline,
                color: valid ? colors.primary : colors.onSurfaceVariant,
                size: 18),
            const SizedBox(width: 6),
            Expanded(
                child: Text(
                    valid ? '服务端已验证 ${guard.entries.length} 个入口' : '独享出口待确认',
                    style: Theme.of(context).textTheme.titleSmall)),
          ]),
          const SizedBox(height: 6),
          if (warning != null) Text(warning),
          if (entry != null) ...[
            Text(
                '${selected ? '组内入口' : '候选入口'}  ${entry.front}${entry.ms == null ? '' : ' · 服务端 ${entry.ms} ms'}'),
            const SizedBox(height: 6),
            Text('选组仅影响新连接。已有连接请重新建立，并核对本机实际出口。',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            if (selected)
              const Text('安全模式已选用此线路')
            else
              FilledButton.tonal(
                  onPressed: busy ? null : () => _select(profile!, group!.name),
                  child: Text(busy ? '正在核对订单…' : '选用独享住宅 IP')),
          ],
        ]));
  }
}

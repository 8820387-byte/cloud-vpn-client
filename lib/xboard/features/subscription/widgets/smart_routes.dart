import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/widgets/cloud_design.dart';

const mediaGroup = '🎬 流媒体';
const aiGroup = '🤖 AI 地区';
const homeGroup = '🏡 共享住宅';

class SmartRoutes extends ConsumerWidget {
  const SmartRoutes({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupsProvider);
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final main = groups.getGroup(mode == Mode.global ? 'GLOBAL' : 'Cloud');
    if (main == null || main.now == PersonalS5.pool) {
      return const SizedBox.shrink();
    }
    final locked = RegExp('独享|🔒').hasMatch(main.realNow);
    final choices = [
      for (final name in [mediaGroup, aiGroup])
        if (groups.getGroup(name) case final Group g) g
    ];
    final hasHome = main.all.any((p) => p.name == homeGroup);
    if (choices.isEmpty && !hasHome) return const SizedBox.shrink();
    return CloudSurface(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (hasHome)
            ListTile(
                leading: const Icon(Icons.home_outlined),
                title: const Text('共享住宅 IP'),
                subtitle: Text(main.now == homeGroup
                    ? '已绑定当前账号'
                    : '自动分配，跟随账号'),
                trailing: Icon(main.now == homeGroup
                    ? Icons.check_circle_rounded
                    : Icons.chevron_right_rounded),
                onTap: () => choose(context, main, locked: locked)),
          for (final g in choices)
            ListTile(
                leading: Icon(g.name == mediaGroup
                    ? Icons.movie_outlined
                    : Icons.auto_awesome_outlined),
                title: Text(g.name == mediaGroup ? '流媒体' : 'AI 服务'),
                trailing: const Icon(Icons.expand_more_rounded),
                subtitle: _flag(context, mode != Mode.rule
                    ? '请切换到极速模式'
                    : locked
                        ? '独享线路已锁定'
                        : label(g.realNow)),
                onTap: () => choose(context, g,
                    locked: locked, requireRules: mode != Mode.rule)),
        ]));
  }

  // Windows has no flag glyphs, so the bundled emoji font draws them.
  Widget _flag(BuildContext context, String text, {bool title = false}) {
    final theme = Theme.of(context);
    return EmojiText(text,
        style: (title ? theme.textTheme.bodyLarge : theme.textTheme.bodyMedium)
            ?.copyWith(
                color: title
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant));
  }

  String label(String s) => ['Cloud', '🤖 AI 服务', ''].contains(s)
      ? '自动 · 默认策略'
      : s.replaceFirst(RegExp(r'^(🎬 |🤖 )'), '');
  Future<void> choose(BuildContext context, Group g,
      {required bool locked, bool requireRules = false}) async {
    if (locked || requireRules) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(locked ? '当前已锁定独享出口。请先从主线路切换至普通节点。' : '按服务分流需要极速模式。')));
      return;
    }
    final personal = g.name == 'Cloud' || g.name == 'GLOBAL';
    final options = personal
        ? g.all
            .where((p) => p.name == homeGroup || p.name == '🚀 自动选择')
            .toList()
        : g.all;
    final profile = globalState.config.currentProfileId;
    final picked = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
                child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                    children: [
                  ListTile(
                      title: Text(personal ? '共享住宅 IP' : g.name,
                          style: Theme.of(ctx).textTheme.titleLarge),
                      subtitle: Text(personal
                          ? '同一账号在不同设备上使用同一个出口，每个出口最多绑定 20 个账号。'
                          : '只列出近期通过检测的地区。同地区有多条线路时自动切换。')),
                  for (final p in options)
                    ListTile(
                        title: _flag(ctx, label(p.name), title: true),
                        selected: p.name == g.now,
                        trailing: p.name == g.now
                            ? const Icon(Icons.check_rounded)
                            : null,
                        onTap: () => Navigator.pop(ctx, p.name))
                ])));
    if (picked == null ||
        picked == g.now ||
        !context.mounted ||
        profile != globalState.config.currentProfileId ||
        PersonalS5.active.value) {
      return;
    }
    await globalState.appController
        .changeProxy(groupName: g.name, proxyName: picked);
  }
}

import 'dart:async';

import 'package:fl_clash/clash/dedicated_route.dart';
import 'package:fl_clash/common/connection_scene.dart';
import 'package:fl_clash/common/protection_stats.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class QuickControls extends ConsumerWidget {
  const QuickControls({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileIdProvider);
    if (profile == null) return const SizedBox.shrink();
    return _Controls(key: ValueKey(profile), id: profile);
  }
}

class _Controls extends ConsumerStatefulWidget {
  final String id;
  const _Controls({super.key, required this.id});
  @override
  ConsumerState<_Controls> createState() => _ControlsState();
}

class _ControlsState extends ConsumerState<_Controls>
    with WidgetsBindingObserver {
  List<ConnectionScene> _scenes = [];
  bool _busy = true;
  Timer? _reset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    await ProtectionStats.init();
    final scenes = await ConnectionScene.load(widget.id);
    if (!mounted) return;
    _tick();
    setState(() {
      _scenes = scenes;
      _busy = false;
    });
  }

  void _tick() {
    _reset?.cancel();
    ProtectionStats.rollDay();
    final n = DateTime.now();
    _reset = Timer(DateTime(n.year, n.month, n.day + 1).difference(n), _tick);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tick();
  }

  @override
  void dispose() {
    _reset?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get current =>
      mounted && ref.read(currentProfileIdProvider) == widget.id;

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> guard(Future<void> Function() task) async {
    if (!current || _busy) return;
    setState(() => _busy = true);
    try {
      await task();
    } catch (_) {
      message('操作未完成，请核对当前线路和拦截设置。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> ads(bool next) async {
    final old = ProtectionStats.enabled.value;
    if (old == next) return;
    await ProtectionStats.setEnabled(next);
    try {
      if (!current) throw StateError('changed');
      await globalState.appController.reloadRouting();
    } catch (_) {
      await ProtectionStats.setEnabled(old);
      if (current) await globalState.appController.reloadRouting();
      rethrow;
    }
  }

  Future<void> save() async {
    final mode = ref.read(patchClashConfigProvider).mode;
    final groups = ref.read(groupsProvider);
    final target =
        groups.getGroup(mode == Mode.global ? 'GLOBAL' : 'Cloud')?.now;
    if (target == null || mode == Mode.direct) {
      message('请先选择一条代理线路。');
      return;
    }
    var label = '';
    final result = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('保存场景'),
              content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('保存当前模式、线路和广告拦截设置。\n$target'),
                    TextField(
                        autofocus: true,
                        maxLength: 18,
                        decoration:
                            const InputDecoration(hintText: '例如 看剧、居家办公'),
                        onChanged: (s) => label = s.trim()),
                  ]),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, label),
                    child: const Text('保存')),
              ],
            ));
    if (!current || result == null) return;
    final entry =
        ConnectionScene(result, mode, target, ProtectionStats.enabled.value);
    if (ConnectionScene.parse(entry.encode()) == null) {
      message('请填写场景名称并确认已选择有效线路。');
      return;
    }
    if (_scenes.any((s) => s.label == result)) {
      message('该名称已使用，请换个名称。');
      return;
    }
    final next = [..._scenes, entry];
    await ConnectionScene.store(widget.id, next);
    _scenes = next;
  }

  Future<void> apply(ConnectionScene scene) async {
    bool valid() {
      if (!current) return false;
      final groups = ref.read(groupsProvider);
      final locked = dedicatedTarget(groups);
      if (globalState.appController.hasDedicatedRoute &&
          (locked == null || locked != scene.route)) {
        return false;
      }
      return dedicatedSelectors.every((name) =>
          groups.getGroup(name)?.all.any((p) => p.name == scene.route) == true);
    }

    if (!valid()) {
      message('该场景的线路不可用，或与当前独享出口冲突。');
      return;
    }
    final controller = globalState.appController;
    final before = ProtectionStats.enabled.value;
    await ads(scene.blockAds);
    if (!valid()) {
      if (current) await ads(before);
      message('线路已变更，请重新选择。');
      return;
    }
    try {
      await controller.changeProxy(groupName: 'Cloud', proxyName: scene.route);
      if (!valid()) {
        if (current) await ads(before);
        message('线路已变化，请重新选择场景。');
        return;
      }
      final live = ref.read(groupsProvider);
      if (!dedicatedSelectors
          .every((name) => live.getGroup(name)?.now == scene.route)) {
        await ads(before);
        message('切换未通过核验，请检查线路。');
        return;
      }
      await controller.changeMode(scene.mode);
      if (current && ref.read(patchClashConfigProvider).mode == scene.mode) {
        message('已切换至「${scene.label}」');
      } else if (current) {
        await ads(before);
        message('模式未能切换，已恢复拦截设置，请核对线路。');
      }
    } catch (_) {
      if (current) await ads(before);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final rules =
        ref.watch(patchClashConfigProvider.select((c) => c.mode == Mode.rule));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: color.surfaceContainerLow,
          child: ListenableBuilder(
              listenable: Listenable.merge(
                  [ProtectionStats.today, ProtectionStats.enabled]),
              builder: (context, _) {
                final enabled = ProtectionStats.enabled.value;
                return SwitchListTile.adaptive(
                  secondary: Icon(Icons.shield_outlined, color: color.primary),
                  title: const Text('广告与追踪拦截'),
                  subtitle: Text(enabled
                      ? rules
                          ? '今日拦截 ${ProtectionStats.today.value} 次 · ${ProtectionStats.domains.length} 条域名规则'
                          : '切换到极速模式后生效'
                      : '在极速模式下过滤常见广告域名'),
                  value: enabled,
                  onChanged: _busy ? null : (next) => guard(() => ads(next)),
                );
              })),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: const Text('保存场景'),
            onPressed: _busy ? null : () => guard(save)),
        for (final scene in _scenes)
          InputChip(
              tooltip:
                  '${scene.route} · ${scene.mode == Mode.global ? '全局' : '规则'} · ${scene.blockAds ? '开启拦截' : '关闭拦截'}',
              avatar: Icon(
                  scene.blockAds
                      ? Icons.shield_outlined
                      : Icons.bookmark_outline_rounded,
                  size: 17),
              label: Text(scene.label),
              onPressed: _busy ? null : () => guard(() => apply(scene)),
              onDeleted: _busy
                  ? null
                  : () => guard(() async {
                        final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                                    title: Text('删除「${scene.label}」？'),
                                    content: const Text('只删除保存的场景，不会更改当前连接。'),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(ctx),
                                          child: const Text('取消')),
                                      FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text('删除'))
                                    ]));
                        if (confirmed != true || !current) return;
                        final next = _scenes.where((s) => s != scene).toList();
                        await ConnectionScene.store(widget.id, next);
                        _scenes = next;
                      })),
      ]),
      const SizedBox(height: 12),
    ]);
  }
}

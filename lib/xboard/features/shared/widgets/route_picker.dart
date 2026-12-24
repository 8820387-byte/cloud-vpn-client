import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/proxies/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cloud_sheet.dart';

typedef RouteLook = ({String title, String? note, String? art, IconData icon});

bool isAutoRoute(String name) => name.contains('自动选择');

/// How a policy entry is shown. The policy name itself is never changed: it is
/// the key sent to the core.
RouteLook routeLook(String name) {
  final plain =
      name.replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '').trim();
  final title = plain.isEmpty ? name : plain;
  if (isAutoRoute(name)) {
    return (
      title: title,
      note: '自动挑选合适的线路',
      art: 'globe',
      icon: Icons.public_rounded
    );
  }
  if (name.contains('共享住宅')) {
    return (
      title: '共享住宅 IP',
      note: '自动分配，跟随账号',
      art: null,
      icon: Icons.home_rounded
    );
  }
  if (name.contains('独享') || name.contains('🔒')) {
    return (
      title: title,
      note: '固定出口，仅你使用',
      art: null,
      icon: Icons.fingerprint_rounded
    );
  }
  const regions = {
    '香港': 'hk',
    '台湾': 'tw',
    '新加坡': 'sg',
    '日本': 'jp',
    '韩国': 'kr',
    '美国': 'us',
  };
  for (final e in regions.entries) {
    if (title.startsWith(e.key)) {
      return (title: title, note: null, art: e.value, icon: Icons.public_rounded);
    }
  }
  return (title: title, note: null, art: null, icon: Icons.public_rounded);
}

/// Automatic selection first, then starred routes, then the server's order.
List<Proxy> orderRoutes(List<Proxy> all, Set<String> stars, String query) {
  final q = query.trim().toLowerCase();
  int rank(Proxy p) => isAutoRoute(p.name) ? 0 : (stars.contains(p.name) ? 1 : 2);
  final shown = all
      .where((p) =>
          q.isEmpty ||
          p.name.toLowerCase().contains(q) ||
          routeLook(p.name).title.toLowerCase().contains(q))
      .toList();
  return [
    for (final r in [0, 1, 2]) ...shown.where((p) => rank(p) == r)
  ];
}

class RoutePicker extends ConsumerStatefulWidget {
  final String groupName;
  final VoidCallback? onMore;
  final Future<void> Function(List<Proxy>)? onTest;
  final Future<void> Function(String proxy)? onPick;
  const RoutePicker({
    super.key,
    required this.groupName,
    this.onMore,
    this.onTest,
    this.onPick,
  });

  @override
  ConsumerState<RoutePicker> createState() => _RoutePickerState();
}

class _RoutePickerState extends ConsumerState<RoutePicker> {
  static const _key = 'cloud_starred_routes';
  final _search = TextEditingController();
  Set<String> _stars = {};
  bool _testing = false;
  String? _picking;

  @override
  void initState() {
    super.initState();
    _loadStars();
    WidgetsBinding.instance.addPostFrameCallback((_) => _test());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Group? get _group {
    for (final g in ref.read(currentGroupsStateProvider).value) {
      if (g.name == widget.groupName) return g;
    }
    return null;
  }

  Future<void> _loadStars() async {
    final list = (await SharedPreferences.getInstance()).getStringList(_key);
    if (mounted && list != null) setState(() => _stars = list.toSet());
  }

  Future<void> _star(String name) async {
    setState(() => _stars =
        _stars.contains(name) ? ({..._stars}..remove(name)) : {..._stars, name});
    await (await SharedPreferences.getInstance())
        .setStringList(_key, _stars.toList());
  }

  Future<void> _test() async {
    final group = _group;
    if (_testing || group == null || !mounted) return;
    setState(() => _testing = true);
    try {
      await (widget.onTest?.call(group.all) ??
          delayTest(group.all, group.testUrl));
    } catch (_) {
      // Rows keep showing the last known latency.
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _pick(Group group, Proxy proxy, bool selected) async {
    if (_picking != null) return;
    if (selected) {
      Navigator.pop(context);
      return;
    }
    if (PersonalS5.active.value) {
      Navigator.pop(context);
      globalState.showNotifier('正在使用自带 S5，请先断开再换线路。');
      return;
    }
    setState(() => _picking = proxy.name);
    try {
      await (widget.onPick?.call(proxy.name) ??
          globalState.appController
              .changeProxy(groupName: group.name, proxyName: proxy.name));
    } finally {
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(currentGroupsStateProvider).value;
    final group = groups.where((g) => g.name == widget.groupName).firstOrNull;
    final now = group?.getCurrentSelectedName(
        ref.watch(selectedMapProvider)[widget.groupName] ?? '');
    final routes = group == null
        ? const <Proxy>[]
        : orderRoutes(group.all, _stars, _search.text);
    return FractionallySizedBox(
      heightFactor: .92,
      child: Column(children: [
        CloudSheetHeader(title: '选择线路', actions: [
          TextButton.icon(
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.speed_rounded, size: 18),
            label: Text(_testing ? '测速中' : '测速'),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '搜索地区',
              prefixIcon: const Icon(Icons.search_rounded, size: 21),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空',
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.cancel_rounded, size: 19)),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
            children: [
              if (routes.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 44),
                  child: Text(
                      group == null ? '暂时没有线路，请刷新订阅后再试。' : '没有找到这个地区，换个名字试试。',
                      textAlign: TextAlign.center),
                ),
              for (final proxy in routes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: RouteRow(
                    key: ValueKey(proxy.name),
                    name: proxy.name,
                    selected: proxy.name == now,
                    busy: proxy.name == _picking,
                    starred: _stars.contains(proxy.name),
                    delay: ref.watch(getDelayProvider(
                        proxyName: proxy.name, testUrl: group!.testUrl)),
                    onStar: isAutoRoute(proxy.name)
                        ? null
                        : () => _star(proxy.name),
                    onTap: () => _pick(group, proxy, proxy.name == now),
                  ),
                ),
              if (widget.onMore != null)
                TextButton(
                    onPressed: widget.onMore, child: const Text('更多线路设置')),
            ],
          ),
        ),
      ]),
    );
  }
}

class RouteRow extends StatelessWidget {
  final String name;
  final bool selected, starred, busy;
  final int? delay;
  final VoidCallback onTap;
  final VoidCallback? onStar;
  const RouteRow({
    super.key,
    required this.name,
    required this.selected,
    required this.starred,
    required this.delay,
    required this.onTap,
    this.onStar,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final night = c.brightness == Brightness.dark;
    final look = routeLook(name);
    final ms = delay;
    final (label, ink) = switch (ms) {
      null => ('—', c.onSurfaceVariant),
      0 => ('测试中', c.onSurfaceVariant),
      < 0 => ('超时', c.error),
      >= 600 => ('$ms ms', Color(night ? 0xffffd890 : 0xff924208)),
      _ => ('$ms ms', Color(night ? 0xff81f2de : 0xff126654)),
    };
    return Material(
      color: selected ? c.primaryContainer : c.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
            color: selected ? c.primary : c.outlineVariant,
            width: selected ? 1.6 : .7),
      ),
      child: Row(children: [
        Expanded(
          child: Semantics(
            selected: selected,
            button: true,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 11, 6, 11),
                child: Row(children: [
                  Container(
                    width: 54,
                    height: 54,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? c.surfaceContainerLow
                          : c.primaryContainer.withValues(alpha: .7),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: TripArt(look.art, icon: look.icon, size: 44),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(look.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 16,
                                height: 1.35,
                                fontWeight: FontWeight.w700)),
                        if (look.note != null)
                          Text(look.note!,
                              style: TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: c.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (busy)
                    const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                  else
                    Text(label,
                        style: TextStyle(
                            color: ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ])),
                ]),
              ),
            ),
          ),
        ),
        if (onStar != null)
          IconButton(
            tooltip: starred ? '取消收藏' : '收藏，排在前面',
            onPressed: onStar,
            icon: Icon(
                starred ? Icons.star_rounded : Icons.star_outline_rounded,
                color: starred ? const Color(0xffe29a00) : c.onSurfaceVariant,
                size: 23),
          )
        else
          SizedBox(
              width: 48,
              child: selected
                  ? Icon(Icons.check_circle_rounded, color: c.primary, size: 22)
                  : null),
      ]),
    );
  }
}

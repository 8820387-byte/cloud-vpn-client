import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/config/wifi_share_page.dart';
import 'package:fl_clash/xboard/features/s5/personal_s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DesktopUpdate extends ConsumerStatefulWidget {
  const DesktopUpdate({super.key, this.compact = false});
  final bool compact;
  @override
  ConsumerState<DesktopUpdate> createState() => _DesktopUpdateState();
}

class _DesktopUpdateState extends ConsumerState<DesktopUpdate> {
  bool busy = false;
  Future<void> check() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await AboutView.checkUpdate(context, ref);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('检查更新失败，请稍后重试。')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = busy ? '检查中' : '检查更新';
    final version = globalState.packageInfo.version;
    return Tooltip(
        message: '跃连 VPN $version · $label',
        child: TextButton(
            style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 10)),
            onPressed: busy ? null : check,
            child: Flex(
                direction: widget.compact ? Axis.vertical : Axis.horizontal,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.system_update_alt_rounded,
                      size: widget.compact ? 20 : 18),
                  SizedBox(
                      width: widget.compact ? 0 : 8,
                      height: widget.compact ? 6 : 0),
                  Flexible(
                      flex: widget.compact ? 0 : 1,
                      child: Text(label,
                          style:
                              TextStyle(fontSize: widget.compact ? 12 : 14))),
                ])));
  }
}

class DesktopNavigation extends ConsumerWidget {
  const DesktopNavigation(
      {super.key,
      required this.labels,
      required this.icons,
      required this.selected,
      required this.onPage});
  final List<String> labels;
  final List<Widget> icons;
  final int selected;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 1020;
    final full = wide && ref.watch(appSettingProvider).showLabel;
    final version = globalState.packageInfo.version;
    return Container(
        width: full ? 190 : 92,
        decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            border:
                Border(right: BorderSide(color: c.outlineVariant, width: .7))),
        child: SafeArea(
            child: Column(children: [
          Expanded(
              child: ListView(
                  padding:
                      const EdgeInsets.symmetric(vertical: 18, horizontal: 9),
                  children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.asset('assets/images/icon.png',
                          width: 38, height: 38)),
                  if (full) ...[
                    const SizedBox(width: 12),
                    const Flexible(
                        child: Text('跃连 VPN',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 19,
                                letterSpacing: -.4)))
                  ]
                ]),
                const SizedBox(height: 27),
                for (int i = 0; i < labels.length; i++) ...[
                  nav(context, icons[i], labels[i], i == selected, full,
                      () => onPage(i)),
                  const SizedBox(height: 7)
                ],
                const Divider(height: 26, indent: 8, endIndent: 8),
                nav(
                    context,
                    const Icon(Icons.speed_rounded),
                    '自带 S5',
                    false,
                    full,
                    () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const PersonalS5Page()))),
                const SizedBox(height: 7),
                nav(
                    context,
                    const Icon(Icons.wifi_tethering_rounded),
                    'Wi-Fi 共享',
                    false,
                    full,
                    () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const WifiSharePage()))),
              ])),
          if (wide)
            IconButton(
                tooltip: full ? '收起侧栏' : '展开侧栏',
                icon: Icon(full ? Icons.chevron_left : Icons.chevron_right),
                onPressed: () => ref
                    .read(appSettingProvider.notifier)
                    .updateState((s) => s.copyWith(showLabel: !full))),
          const Divider(height: 12, indent: 15, endIndent: 15),
          DesktopUpdate(compact: !full),
          Text('v$version',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: c.onSurfaceVariant)),
          const SizedBox(height: 16)
        ])));
  }

  Widget nav(BuildContext context, Widget icon, String label, bool current,
      bool full, VoidCallback tap) {
    final c = Theme.of(context).colorScheme;
    final ink = current ? c.onPrimaryContainer : c.onSurfaceVariant;
    return Semantics(
        selected: current,
        button: true,
        child: Material(
            borderRadius: BorderRadius.circular(16),
            color: current ? c.primaryContainer : Colors.transparent,
            child: InkWell(
                onTap: tap,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                    padding: EdgeInsets.symmetric(
                        vertical: 13, horizontal: full ? 14 : 3),
                    child: Flex(
                        direction: full ? Axis.horizontal : Axis.vertical,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconTheme(
                              data: IconThemeData(color: ink, size: 22),
                              child: icon),
                          SizedBox(width: full ? 14 : 0, height: full ? 0 : 5),
                          Flexible(
                              flex: full ? 1 : 0,
                              child: Text(label,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: ink,
                                      fontSize: full ? 15 : 12,
                                      fontWeight: current
                                          ? FontWeight.w700
                                          : FontWeight.w500)))
                        ])))));
  }
}

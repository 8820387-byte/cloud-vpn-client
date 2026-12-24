import 'package:flutter/material.dart';
import 'cloud_design.dart';
import 'cloud_glass.dart';

class CloudConnection extends StatelessWidget {
  final bool active, busy;
  final String status;
  final String? time, pauseTime;
  final VoidCallback? onToggle;
  final ValueChanged<int> onPause;
  const CloudConnection({
    super.key,
    required this.active,
    required this.busy,
    required this.status,
    required this.time,
    required this.pauseTime,
    required this.onToggle,
    required this.onPause,
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final night = c.brightness == Brightness.dark;
    final paused = pauseTime != null && !busy;
    final running = active && !busy && !paused;
    final indicator = busy || paused
        ? (night ? const Color(0xffffcf89) : const Color(0xffa85406))
        : running
            ? (night ? const Color(0xff62eaca) : const Color(0xff037961))
            : c.onSurfaceVariant;
    final onSurface = c.onSurface;
    final visual = night ? 'nocturne' : 'dawn';
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final speed =
        disableMotion ? Duration.zero : const Duration(milliseconds: 320);
    return Column(
      children: [
        RepaintBoundary(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: AspectRatio(
              aspectRatio: 1.85,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedOpacity(
                    duration: speed,
                    opacity: running
                        ? 1.0
                        : busy
                            ? 0.82
                            : 0.63,
                    child: Image.asset(
                      'assets/images/cloud_$visual.webp',
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          c.surface,
                          c.surface.withValues(alpha: 0),
                          c.surface.withValues(alpha: 0),
                          c.surface,
                        ],
                        stops: const [0, .14, .82, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 3),
        Semantics(
          liveRegion: true,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: indicator,
                  ),
                )
              else
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: indicator,
                    boxShadow: [
                      BoxShadow(
                        color: indicator.withValues(alpha: .14),
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 11),
              Flexible(
                child: Text(
                  paused ? '已暂停' : status,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: indicator,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: AnimatedSwitcher(
            duration: speed,
            child: running || paused
                ? FittedBox(
                    key: const ValueKey('clock'),
                    fit: BoxFit.scaleDown,
                    child: Text(
                      paused ? pauseTime! : time ?? '',
                      style: TextStyle(
                        fontSize: 42,
                        letterSpacing: -1.2,
                        height: 1.22,
                        color: onSurface,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  )
                : FittedBox(
                    key: const ValueKey('idle'),
                    fit: BoxFit.scaleDown,
                    child: Text(
                      busy ? '请稍候' : '00:00:00',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        fontSize: busy ? 29 : 42,
                        height: 1.22,
                        letterSpacing: -1.2,
                        color: c.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
          ),
        ),
        if (paused)
          Text(
            '倒计时结束后自动恢复',
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
          ),
        const SizedBox(height: 19),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(54, 56),
                    textStyle:
                        Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                  ),
                  onPressed: busy ? null : onToggle,
                  icon: Icon(
                    paused
                        ? Icons.play_arrow_rounded
                        : Icons.power_settings_new_rounded,
                    size: 22,
                  ),
                  label: Text(
                    busy
                        ? status
                        : paused
                            ? '立即恢复'
                            : running
                                ? '断开连接'
                                : '一键连接',
                  ),
                ),
              ),
              if (running) ...[
                const SizedBox(width: 12),
                Material(
                  color: c.surfaceContainerHigh,
                  shape: const CircleBorder(),
                  child: PopupMenuButton<int>(
                    tooltip: '暂停连接',
                    borderRadius: BorderRadius.circular(40),
                    position: PopupMenuPosition.under,
                    onSelected: onPause,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 5, child: Text('暂停 5 分钟')),
                      PopupMenuItem(value: 30, child: Text('暂停 30 分钟')),
                      PopupMenuItem(value: 60, child: Text('暂停 1 小时')),
                    ],
                    child: const SizedBox.square(
                      dimension: 56,
                      child: Icon(Icons.pause_rounded, size: 26),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class CloudRouteTile extends StatelessWidget {
  final String title;
  final Widget latency;
  final VoidCallback onOpen;
  final bool empty;
  const CloudRouteTile({
    super.key,
    required this.title,
    required this.latency,
    required this.onOpen,
    this.empty = false,
  });
  @override
  Widget build(BuildContext context) => CloudGlassCard(
      child: CloudGlassRow(
          title: title, subtitle: latency, onTap: onOpen, empty: empty));
}

/// Its tap target only runs the existing manual test. Tapping the rest of the
/// glass tile continues to open the route picker.
class CloudRouteLatency extends StatelessWidget {
  final int? delay;
  final VoidCallback onTest;
  const CloudRouteLatency(
      {super.key, required this.delay, required this.onTest});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final night = c.brightness == Brightness.dark;
    final ms = delay;
    final failed = ms != null && ms < 0;
    final color = failed
        ? c.error
        : ms != null && ms >= 600
            ? Color(night ? 0xffffd890 : 0xff924208)
            : Color(night ? 0xff81f2de : 0xff126654);
    final label = switch (ms) {
      null => '自动测试中',
      0 => '测试中',
      < 0 => '超时',
      _ => '$ms ms',
    };
    final ink = ms == null || ms == 0 ? c.primary : color;
    return Semantics(
      button: true,
      hint: '重新测试延迟',
      child: InkWell(
        onTap: onTest,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          margin: const EdgeInsets.only(top: 5, bottom: 13),
          constraints: const BoxConstraints(minHeight: 26),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: ink.withValues(alpha: night ? .13 : .085),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ink.withValues(alpha: .12), width: .65),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (ms == 0)
              SizedBox.square(
                  dimension: 11,
                  child:
                      CircularProgressIndicator(strokeWidth: 1.5, color: ink))
            else
              Icon(
                  ms == null
                      ? Icons.refresh_rounded
                      : failed
                          ? Icons.timer_off_outlined
                          : Icons.signal_cellular_alt_rounded,
                  size: 15,
                  color: ink),
            const SizedBox(width: 4),
            Flexible(
                child: Text(label,
                    style: TextStyle(
                        color: ink,
                        fontSize: 12,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()]))),
          ]),
        ),
      ),
    );
  }
}

class CloudHomeLayout extends StatelessWidget {
  final Widget connection, route, modes, passport, notice, usage;
  final Widget? intelligent;
  final bool desktop;
  const CloudHomeLayout({
    super.key,
    this.desktop=false,
    this.intelligent,
    required this.connection,
    required this.route,
    required this.modes,
    required this.passport,
    required this.notice,
    required this.usage,
  });
  @override
  Widget build(BuildContext context) {
    if(desktop) {
      return SafeArea(child:LayoutBuilder(builder:(context,box){
        final roomy=box.maxWidth>=700 && (box.maxWidth>=750 || MediaQuery.textScalerOf(context).scale(14)<=17);
        final inset=box.maxWidth>=960?24.0:box.maxWidth<480?12.0:16.0;
        final controls=CloudSurface(padding:const EdgeInsets.fromLTRB(0,0,0,22),
          child:Column(children:[connection,const SizedBox(height:20),
            Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:route),
            const SizedBox(height:14),Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:modes)]));
        final status=Column(crossAxisAlignment:CrossAxisAlignment.stretch,
          children:[if(intelligent!=null)intelligent!,const SizedBox(height:12),
            passport,const SizedBox(height:12),usage,notice]);
        return Align(alignment:Alignment.topCenter,child:ConstrainedBox(
          constraints:const BoxConstraints(maxWidth:1200),
          child:ListView(padding:EdgeInsets.fromLTRB(inset,12,inset,24),
            children:[
            if(roomy) Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Expanded(flex:11,child:controls),const SizedBox(width:16),
              Expanded(flex:10,child:status)])
            else ...[controls,const SizedBox(height:16),status],
          ])));
      }));
    }
    return SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 570),
            child: ListView(
              padding: const EdgeInsets.only(bottom: 26),
              children: [
                connection,
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      route,
                      const SizedBox(height: 13),
                      modes,
                      const SizedBox(height: 16),
                      if(intelligent!=null)...[intelligent!,const SizedBox(height:12)],
                      passport,
                      const SizedBox(height: 14),
                      notice,
                      usage,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }
}

class CloudAccountMenu extends StatelessWidget {
  final String email;
  final List<VoidCallback> actions;
  const CloudAccountMenu({
    super.key,
    required this.email,
    required this.actions,
  });
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    const items = [
      (Icons.fingerprint_rounded, '我的独享住宅 IP'),
      (Icons.alt_route_rounded, '网站分流'),
      (Icons.headset_mic_outlined, '在线客服'),
      (Icons.tune_rounded, '高级网络设置'),
      (Icons.devices_rounded, '登录设备'),
      (Icons.speed_rounded, '自带 S5 加速'),
      (Icons.wifi_tethering_rounded, 'Wi-Fi 共享'),
      (Icons.settings_outlined, '设置'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CloudHorizon(title: '我的账户', subtitle: email),
        const SizedBox(height: 18),
        CloudSurface(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            children: [
              for (int i = 0; i < items.length && i < actions.length; i++) ...[
                if (i > 0) const Divider(indent: 55, endIndent: 17),
                ListTile(
                  leading: Icon(items[i].$1, color: c.primary, size: 22),
                  minLeadingWidth: 22,
                  title: Text(items[i].$2),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: c.onSurfaceVariant,
                    size: 22,
                  ),
                  onTap: actions[i],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class XBoardConnectButton extends ConsumerWidget {
  const XBoardConnectButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final time = ref.watch(runTimeProvider);
    final ready = ref.watch(startButtonSelectorStateProvider);
    final active = time != null;
    return ListenableBuilder(
        listenable: Listenable.merge([connectionTransition, vpnPause]),
        builder: (context, _) {
          final phase = connectionTransition.value;
          final seconds = vpnPause.value;
          String two(int n) => n.toString().padLeft(2, '0');
          final countdown = seconds == null
              ? null
              : '${two(seconds ~/ 60)}:${two(seconds % 60)}';
          return CloudConnection(
              active: active,
              busy: phase != null,
              status: switch (phase) {
                ConnectionPhase.stopping => '正在断开',
                ConnectionPhase.restarting => '正在重新连接',
                ConnectionPhase.starting => '正在连接',
                null => active ? '已连接' : '未连接',
              },
              time: time == null ? null : utils.getTimeText(time),
              pauseTime: countdown,
              onPause: (minutes) =>
                  switchConnection(context, pause: Duration(minutes: minutes)),
              onToggle: () {
                if (seconds != null) {
                  switchConnection(context, resume: true);
                  return;
                }
                if (!active && (!ready.isInit || !ready.hasProfile)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('节点尚未就绪，请先开通套餐或刷新订阅。')));
                  return;
                }
                switchConnection(context);
              });
        });
  }
}

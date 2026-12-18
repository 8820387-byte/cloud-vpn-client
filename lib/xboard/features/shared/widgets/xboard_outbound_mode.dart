import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/xboard/services/services.dart';
import 'tun_introduction_dialog.dart';

class XBoardOutboundMode extends StatelessWidget {
  const XBoardOutboundMode({super.key});
  Future<void> _handleTunToggle(
      BuildContext context, WidgetRef ref, bool selected) async {
    if (selected) {
      final storageService = ref.read(storageServiceProvider);
      final hasShownResult = await storageService.hasTunFirstUseShown();
      final hasShown = hasShownResult.dataOrNull ?? false;
      if (!hasShown) {
        if (context.mounted) {
          final shouldEnable = await TunIntroductionDialog.show(context);
          if (shouldEnable == true) {
            await storageService.markTunFirstUseShown();
            ref.read(patchClashConfigProvider.notifier).updateState(
                  (state) => state.copyWith.tun(enable: true),
                );
          }
        }
      } else {
        ref.read(patchClashConfigProvider.notifier).updateState(
              (state) => state.copyWith.tun(enable: true),
            );
      }
    } else {
      ref.read(patchClashConfigProvider.notifier).updateState(
            (state) => state.copyWith.tun(enable: false),
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final mode =
            ref.watch(patchClashConfigProvider.select((state) => state.mode));
        final tunEnabled = ref.watch(
            patchClashConfigProvider.select((state) => state.tun.enable));
        return Column(children: [
          CloudSegments(
              labels: const ['极速模式', '安全模式'],
              icons: const [Icons.bolt_rounded, Icons.shield_outlined],
              active: mode == Mode.rule
                  ? 0
                  : mode == Mode.global
                      ? 1
                      : -1,
              onChange: (i) => globalState.appController
                  .changeMode(i == 0 ? Mode.rule : Mode.global)),
          Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                  mode == Mode.rule
                      ? '智能分流，按规则选择线路'
                      : mode == Mode.global
                          ? '全局模式，使用所选线路'
                          : '当前为直连模式',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant))),
          if (system.isDesktop)
            SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('接管系统流量（TUN）'),
                value: tunEnabled,
                onChanged: (value) => _handleTunToggle(context, ref, value)),
        ]);
      },
    );
  }
}

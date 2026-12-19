import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';

import '../services/upgrade_review.dart';

/// Shown above the navigator so a failed check is visible even after a silent
/// launch or a change of account. Dismissing protection never connects.
class UpgradeReviewNotice extends StatelessWidget {
  final Widget child;
  const UpgradeReviewNotice({super.key, required this.child});

  Future<void> _abandon() async {
    final context = globalState.navigatorKey.currentContext;
    if (context == null || upgradeGate.checking) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('放弃本次升级复核？'),
        content: const Text('这会清除升级前的线路记录。下次连接可能使用其他 IP。当前保持断开，请自行选择线路。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留保护')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认放弃')),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await upgradeGate.abandon();
      } catch (_) {
        upgradeGate.notice.value = '本地记录未能清除，已保持断开。';
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        // Paint the banner after the route so its semantics remain reachable.
        verticalDirection: VerticalDirection.up,
        children: [
          Expanded(child: child),
          ValueListenableBuilder<String?>(
            valueListenable: upgradeGate.notice,
            builder: (context, text, _) {
              if (text == null) return const SizedBox.shrink();
              final busy = upgradeGate.checking;
              return Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(children: [
                      const Icon(Icons.shield_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(busy ? text : '已暂停连接。$text',
                              maxLines: 4, overflow: TextOverflow.ellipsis)),
                      if (!busy) ...[
                        TextButton(
                            onPressed: () =>
                                globalState.appController.reviewUpgrade(),
                            child: const Text('复核')),
                        // This banner is above the Navigator in MaterialApp.builder.
                        // Tooltips need its Overlay. Label the icon directly instead.
                        IconButton(
                            onPressed: _abandon,
                            icon: const Icon(Icons.more_horiz,
                                semanticLabel: '放弃本次复核')),
                      ],
                    ]),
                  ),
                ),
              );
            },
          ),
        ],
      );
}

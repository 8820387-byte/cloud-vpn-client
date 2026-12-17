import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/xboard/features/invite/dialogs/theme_dialog.dart';
import 'package:fl_clash/xboard/features/invite/dialogs/logout_dialog.dart';

class UserMenuWidget extends ConsumerWidget {
  const UserMenuWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final automatic =
        ref.watch(appSettingProvider.select((s) => s.autoCheckUpdate));
    return PopupMenuButton<String>(
      icon: const Icon(Icons.person),
      tooltip: appLocalizations.userCenter,
      onSelected: (value) {
        if (value == 'theme') {
          _showThemeDialog(context);
        } else if (value == 'checkUpdate') {
          AboutView.checkUpdate(context, ref);
        } else if (value == 'autoUpdate') {
          ref.read(appSettingProvider.notifier).updateState(
                (s) => s.copyWith(autoCheckUpdate: !s.autoCheckUpdate),
              );
        } else if (value == 'logout') {
          _showLogoutDialog(context);
        }
      },
      itemBuilder: (BuildContext context) => [
        PopupMenuItem<String>(
          value: 'theme',
          child: Row(
            children: [
              const Icon(Icons.brightness_6),
              const SizedBox(width: 8),
              Text(appLocalizations.switchTheme),
            ],
          ),
        ),
        if (Platform.isMacOS || Platform.isWindows || Platform.isAndroid) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'checkUpdate',
            child: Row(
              children: [
                const Icon(Icons.system_update_alt),
                const SizedBox(width: 8),
                Text(appLocalizations.checkUpdate),
              ],
            ),
          ),
          CheckedPopupMenuItem<String>(
            value: 'autoUpdate',
            checked: automatic,
            child: Text(appLocalizations.autoCheckUpdate),
          ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'logout',
          child: Row(
            children: [
              const Icon(Icons.logout, color: Colors.red),
              const SizedBox(width: 8),
              Text(appLocalizations.logout,
                  style: const TextStyle(color: Colors.red)),
            ],
          ),
        ),
      ],
    );
  }

  void _showThemeDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const ThemeDialog(),
    );
  }

  void _showLogoutDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const LogoutDialog(),
    );
  }
}

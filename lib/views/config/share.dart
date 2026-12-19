import 'dart:io';

import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:fl_clash/common/personal_s5.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ShareTile extends ConsumerStatefulWidget {
  const ShareTile({super.key});
  @override
  ConsumerState<ShareTile> createState() => _ShareTileState();
}

class _ShareTileState extends ConsumerState<ShareTile> {
  bool _busy = false;
  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> start() async {
    if(PersonalS5.active.value){
      message('自带 S5 仅限本人使用，请先断开加速。');
      return;
    }
    if (_busy) return;
    final controller = TextEditingController();
    setState(() => _busy = true);
    try {
      final config = ref.read(patchClashConfigProvider);
      final id = ref.read(currentProfileIdProvider);
      if (!globalState.isStart ||
          config.mode == Mode.direct ||
          id == null ||
          config.mixedPort <= 0) {
        message('请先连接 VPN，并开启混合代理端口。');
        return;
      }
      final addresses = await LanShare.networks();
      if (!mounted) return;
      if (addresses.isEmpty) {
        message('没有找到可共享的局域网地址。');
        return;
      }
      String local = addresses.first;
      final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => StatefulBuilder(
              builder: (ctx, update) => AlertDialog(
                    title: const Text('临时共享代理'),
                    content: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.router_rounded, size: 34),
                      const Text('仅在信任的家庭局域网使用。代理认证信息会在本地网络上传输，请使用一次性密码。'),
                      DropdownButton<String>(
                          isExpanded: true,
                          value: local,
                          items: [
                            for (final address in addresses)
                              DropdownMenuItem(
                                  value: address, child: Text(address))
                          ],
                          onChanged: (value) =>
                              update(() => local = value ?? local)),
                      TextField(
                          controller: controller,
                          obscureText: true,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: const InputDecoration(
                              labelText: '临时密码',
                              helperText: '12 至 64 位可见英文字符，不含空格'),
                          onChanged: (_) => update(() {})),
                      const SizedBox(height: 10),
                      const Text(
                          '另一台设备连接相同 Wi-Fi，打开手动 HTTP 代理。填写共享后显示的地址和端口，用户名为 cloud。支持带认证的 HTTPS 隧道，仅限 443 端口。'),
                    ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: RegExp(r'^[!-~]{12,64}$')
                                  .hasMatch(controller.text)
                              ? () => Navigator.pop(ctx, true)
                              : null,
                          child: const Text('共享 30 分钟'))
                    ],
                  )));
      if (ok != true || !mounted || ref.read(currentProfileIdProvider) != id) {
        return;
      }
      final started = globalState.startTime;
      await LanShare.instance.start(
          InternetAddress(local),
          config.mixedPort,
          controller.text,
          () =>
              !PersonalS5.active.value && globalState.isStart &&
              globalState.startTime == started &&
              globalState.config.currentProfileId == id &&
              globalState.config.patchClashConfig.mode != Mode.direct &&
              globalState.config.patchClashConfig.mixedPort ==
                  config.mixedPort);
    } catch (_) {
      message('共享没有开启，请检查局域网连接和本机防火墙。');
    } finally {
      controller.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.dispose();
      });
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
      valueListenable: LanShare.instance.address,
      builder: (context, address, _) => ListTile(
            leading: const Icon(Icons.router_outlined),
            title: Text(address == null ? '局域网临时共享' : '共享中 · 点按关闭'),
            subtitle: Text(address == null
                ? '同网段设备 · 仅 HTTPS · 30 分钟后关闭'
                : '$address\n用户名 cloud · 使用刚设置的临时密码'),
            onTap: _busy
                ? null
                : address == null
                    ? start
                    : LanShare.instance.stop,
          ));
}

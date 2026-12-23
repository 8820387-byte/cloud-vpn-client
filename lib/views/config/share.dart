import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/views/config/wifi_share_page.dart';
import 'package:flutter/material.dart';

class ShareTile extends StatelessWidget {
  const ShareTile({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<LanShareSession?>(
        valueListenable: LanShare.instance.session,
        builder: (context, active, _) => ListTile(
          leading: Icon(
            active != null
                ? Icons.wifi_tethering_rounded
                : Icons.wifi_tethering_outlined,
          ),
          title: Text(active == null ? 'Wi-Fi 共享' : 'Wi-Fi 共享 · 运行中'),
          subtitle: Text(
            active == null
                ? '同 Wi-Fi / 热点设备共享 VPN（HTTP / SOCKS5）'
                : '${active.address}${active.hasAuth ? ' · 已设密码' : ' · 免密'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const WifiSharePage()),
          ),
        ),
      );
}

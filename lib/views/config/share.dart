import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/common/windows_hotspot.dart';
import 'package:fl_clash/views/config/wifi_share_page.dart';
import 'package:flutter/material.dart';

class ShareTile extends StatelessWidget {
  const ShareTile({super.key});

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<WindowsHotspotSession?>(
        valueListenable: WindowsHotspot.instance.session,
        builder: (context, hotspot, _) => ValueListenableBuilder<LanShareSession?>(
          valueListenable: LanShare.instance.session,
          builder: (context, proxy, _) {
            final running = hotspot != null || proxy != null;
            final subtitle = hotspot != null
                ? 'Wi-Fi 热点：${hotspot.ssid}${hotspot.transparentVpn ? '（免代理）' : ''}'
                : proxy != null
                    ? '代理共享：${proxy.address}${proxy.hasAuth ? ' · 已设密码' : ' · 免密'}'
                    : '一键创建可连接 Wi-Fi 热点或共享局域网代理';
            return ListTile(
              leading: Icon(
                running
                    ? Icons.wifi_tethering_rounded
                    : Icons.wifi_tethering_outlined,
              ),
              title: Text(running ? 'Wi-Fi 共享 · 运行中' : 'Wi-Fi 共享'),
              subtitle: Text(subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WifiSharePage()),
              ),
            );
          },
        ),
      );
}

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/network_protection.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:fl_clash/common/tcp_fallback.dart';
import 'package:fl_clash/common/trusted_wifi.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../access.dart';
import 'dns.dart';
import 'network.dart';
import 'share.dart';

class ProtectionPage extends ConsumerStatefulWidget {
  const ProtectionPage({super.key});
  @override
  ConsumerState<ProtectionPage> createState() => _ProtectionPageState();
}

class _ProtectionPageState extends ConsumerState<ProtectionPage>
    with WidgetsBindingObserver {
  bool? _strict;
  bool _loaded = false, _saving = false;
  String? _error;
  AndroidProtection _status = AndroidProtection.unknown;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (Platform.isAndroid) {
      _status = await NetworkProtection.status();
    } else {
      _strict = await NetworkProtection.readStrict();
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _setStrict(bool enabled) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final old = _strict;
    bool saved = false;
    try {
      await NetworkProtection.saveStrict(enabled);
      saved = true;
      await globalState.appController.reloadRouting();
      _strict = enabled;
    } catch (_) {
      _error = '更改未生效，请检查 TUN 权限和订阅后重试。';
      if (saved) {
        try {
          await NetworkProtection.saveStrict(old);
          await globalState.appController.reloadRouting();
        } catch (_) {
          _strict = await NetworkProtection.readStrict();
          _error = '无法确认当前路由，请重新连接并检查设置。';
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tun = ref.watch(patchClashConfigProvider.select((p) => p.tun.enable));
    final real = ref.watch(realTunEnableProvider);
    final started = ref.watch(runTimeProvider.select((value) => value != null));
    final status = started ? _status : AndroidProtection.unknown;
    return Scaffold(
      appBar: AppBar(title: const Text('高级网络设置')),
      body: SafeArea(
          child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
              children: [
                Card(
                    elevation: 0,
                    color: colors.primaryContainer.withValues(alpha: .45),
                    child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.shield_outlined,
                                color: colors.primary, size: 32),
                            const SizedBox(height: 12),
                            Text(Platform.isAndroid ? '断网锁' : 'TUN 严格路由',
                                style: Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 10),
                            if (Platform.isAndroid) ...[
                              Text(
                                  switch (status) {
                                    AndroidProtection.locked => '系统已开启断网锁',
                                    AndroidProtection.always =>
                                      '已始终开启 VPN，还需阻止无 VPN 连接',
                                    AndroidProtection.off => '系统断网锁未开启',
                                    AndroidProtection.unknown =>
                                      '请到系统设置确认断网锁状态',
                                  },
                                  style: TextStyle(
                                      color: colors.primary,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 10),
                              const Text(
                                  '1. 在系统 VPN 列表中，点 Cloud 右侧的设置。\n2. 开启「始终开启 VPN」。\n3. 开启「阻止无 VPN 连接」。',
                                  style: TextStyle(height: 1.65)),
                              const SizedBox(height: 10),
                              const Text(
                                  '开启后，暂停 VPN 或使用排除的应用时可能无法联网。酒店、机场 Wi-Fi 可能需要先登录。'),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                  icon: const Icon(Icons.open_in_new),
                                  label: const Text('打开系统 VPN 设置'),
                                  onPressed: () async {
                                    final ok =
                                        await NetworkProtection.androidAction(
                                            'openVpnSettings');
                                    if (!ok && mounted) {
                                      setState(
                                          () => _error = '请在手机系统设置中搜索「VPN」。');
                                    }
                                  }),
                            ] else ...[
                              const Text(
                                  '启用后，TUN 工作时会要求内核使用严格路由。关闭 VPN 或退出应用后，系统仍可能直连。不同系统的支持程度不同。'),
                              const TUNItem(),
                              SwitchListTile.adaptive(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('使用严格路由'),
                                  subtitle: Text(!tun
                                      ? '先开启 TUN 模式'
                                      : started && !real
                                          ? 'TUN 未获得权限，请检查系统授权'
                                          : _strict == null
                                              ? '当前沿用订阅设置'
                                              : !started
                                                  ? '下次连接时应用'
                                                  : '仅在 TUN 工作期间生效'),
                                  value: _strict == true,
                                  onChanged: tun && _loaded && !_saving
                                      ? _setStrict
                                      : null),
                            ],
                            if (_error != null)
                              Text(_error!,
                                  style: TextStyle(color: colors.error)),
                          ],
                        ))),
                const SizedBox(height: 12),
                const EmergencyEntry(),
                const ShareTile(),
                if (Platform.isAndroid) const TrustWifiTile(),
                if (Platform.isAndroid)
                  ListTile(
                    leading: const Icon(Icons.apps_rounded),
                    title: const Text('分应用代理'),
                    subtitle: const Text('仅代理选中的应用，或排除指定应用'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => Scaffold(
                                appBar: AppBar(title: const Text('分应用代理')),
                                body: const SafeArea(child: AccessView())))),
                  ),
                ListTile(
                    leading: const Icon(Icons.dns_outlined),
                    title: const Text('DNS 设置'),
                    subtitle: const Text('域名解析与回退选项'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => Scaffold(
                                appBar: AppBar(title: const Text('DNS 设置')),
                                body: const SafeArea(child: DnsListView()))))),
              ]),
        ),
      )),
    );
  }
}

class TrustWifiTile extends StatefulWidget {
  const TrustWifiTile({super.key});
  @override
  State<TrustWifiTile> createState() => _TrustWifiTileState();
}

class _TrustWifiTileState extends State<TrustWifiTile> {
  bool _busy = false;
  String? _message;
  Future<void> _change(bool next) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final ok = await TrustedWifi.pair(next);
      if (!ok) _message = '请连接已认证的 Wi-Fi，打开定位并允许精确位置。需要 Android 10 或更新版本。';
    } on Exception {
      _message = '暂时无法保存网络，请重试。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
      future: TrustedWifi.isPaired(),
      builder: (context, state) => SwitchListTile.adaptive(
            secondary: const Icon(Icons.wifi_lock_outlined),
            title: Text(state.data == true ? '信任的 Wi-Fi 已保存' : '信任当前 Wi-Fi'),
            subtitle: Text(_message ??
                '识别家中路由器后暂停共享 VPN，离开时恢复。仅在应用运行时生效。独享与断网锁优先。需要位置权限，只在本机保存网络指纹。'),
            value: state.data == true,
            onChanged: _busy || !state.hasData ? null : _change,
          ));
}

class EmergencyEntry extends ConsumerStatefulWidget {
  const EmergencyEntry({super.key});

  @override
  ConsumerState<EmergencyEntry> createState() => _EmergencyEntryState();
}

class _EmergencyEntryState extends ConsumerState<EmergencyEntry> {
  String? _error;
  bool _busy = false;

  Future<void> _change(String id, bool next) async {
    setState(() {
      _error = null;
      _busy = true;
    });
    bool saved = false;
    try {
      if (next) {
        final raw = await globalState.getProfileConfig(id);
        if (!TcpFallback.apply(raw)) {
          if (mounted) {
            setState(() => _error = '此订阅没有可切换的共享 TCP 入口，或正在使用独享线路。已保留原出口。');
          }
          return;
        }
      }
      if (!mounted || ref.read(currentProfileIdProvider) != id) return;
      await TcpFallback.save(id, next);
      saved = true;
      await globalState.appController.reloadRouting();
      if (next && mounted && ref.read(currentProfileIdProvider) == id) {
        final live = ref.read(groupsProvider);
        if (['GLOBAL', 'Cloud'].any((name) =>
            !live.any((g) => g.name == name && g.now == TcpFallback.auto))) {
          throw StateError('selector mismatch');
        }
      }
    } catch (_) {
      if (saved) {
        try {
          await TcpFallback.save(id, !next);
          await globalState.appController.reloadRouting();
        } catch (_) {
          if (mounted) setState(() => _error = '恢复失败，请检查订阅并重新连接。');
          return;
        }
      }
      if (mounted) setState(() => _error = '切换失败，请刷新订阅后重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(currentProfileIdProvider);
    if (id == null) return const SizedBox.shrink();
    return FutureBuilder<bool>(
        key: ValueKey(id),
        future: TcpFallback.enabled(id),
        builder: (context, snap) => SwitchListTile.adaptive(
              secondary: const Icon(Icons.network_check_rounded),
              title: const Text('应急连接 · TCP'),
              subtitle: Text(
                  _error ?? 'UDP 受限时切换到自动选择中的加密 TCP 入口。仅适用于共享订阅，手动选区仍使用原线路。'),
              value: snap.data == true,
              onChanged:
                  !snap.hasData || _busy ? null : (value) => _change(id, value),
            ));
  }
}

class WifiLoginNotice extends StatefulWidget {
  const WifiLoginNotice({super.key});
  @override
  State<WifiLoginNotice> createState() => _WifiLoginNoticeState();
}

class _WifiLoginNoticeState extends State<WifiLoginNotice>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _required = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    portalRefresh.addListener(_schedule);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final generation = ++_generation;
    _timer = Timer(const Duration(milliseconds: 700), () async {
      final required = await NetworkProtection.androidAction('needsWifiLogin');
      if (!mounted || generation != _generation) return;
      setState(() => _required = required);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    portalRefresh.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_required) return const SizedBox.shrink();
    return Card(
        margin: const EdgeInsets.fromLTRB(18, 8, 18, 6),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('此 Wi-Fi 需要登录',
                  style: Theme.of(context).textTheme.titleMedium),
              const Text('请先完成 Wi-Fi 认证。Cloud 会保留当前的 VPN 和断网锁设置。'),
              Wrap(spacing: 8, children: [
                TextButton(
                    onPressed: () async {
                      final ok = await NetworkProtection.androidAction(
                          'openWifiSettings');
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('请打开系统 Wi-Fi 设置，点击当前网络登录。')));
                      }
                    },
                    child: const Text('去登录 Wi-Fi')),
                TextButton(
                    onPressed: () async {
                      final pending = await NetworkProtection.androidAction(
                          'needsWifiLogin');
                      if (!context.mounted) return;
                      if (pending) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('系统仍在等待 Wi-Fi 认证。')));
                        return;
                      }
                      if (!globalState.isStart) {
                        await switchConnection(context, resume: true);
                      }
                      _schedule();
                    },
                    child: const Text('登录后恢复 VPN')),
              ]),
            ])));
  }
}

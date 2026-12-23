import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class WifiSharePage extends ConsumerStatefulWidget {
  const WifiSharePage({super.key});

  @override
  ConsumerState<WifiSharePage> createState() => _WifiSharePageState();
}

class _WifiSharePageState extends ConsumerState<WifiSharePage> {
  List<LanNetwork> _networks = const [];
  String? _selectedIp;
  bool _loadingNets = true;
  bool _busy = false;
  bool _requireAuth = false;
  int _durationMinutes = 0; // 0 = 跟随 VPN 断开
  final _passwordCtrl = TextEditingController();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _passwordCtrl.text = LanShare.generatePin();
    final active = LanShare.instance.session.value;
    if (active != null) {
      _selectedIp = active.host;
      _requireAuth = active.hasAuth;
      if (active.password != null) _passwordCtrl.text = active.password!;
    }
    unawaited(_refreshNetworks());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && LanShare.instance.session.value?.expiresAt != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    _toast('已复制$label：$value');
  }

  Future<void> _refreshNetworks() async {
    if (mounted) setState(() => _loadingNets = true);
    try {
      final list = await LanShare.networkEntries();
      if (!mounted) return;
      setState(() {
        _networks = list;
        if (list.isEmpty) {
          _selectedIp = null;
        } else if (_selectedIp == null ||
            !list.any((n) => n.address == _selectedIp)) {
          _selectedIp = list.first.address;
        }
      });
    } finally {
      if (mounted) setState(() => _loadingNets = false);
    }
  }

  Future<void> _start() async {
    if (_busy) return;
    if (PersonalS5.active.value) {
      _toast('自带 S5 加速仅限本机使用，请先断开后再开启 Wi-Fi 共享。');
      return;
    }
    final config = ref.read(patchClashConfigProvider);
    final profileId = ref.read(currentProfileIdProvider);
    if (!globalState.isStart ||
        config.mode == Mode.direct ||
        profileId == null ||
        config.mixedPort <= 0) {
      _toast('请先连接跃连 VPN（非直连模式），再开启 Wi-Fi 共享。');
      return;
    }
    if (_selectedIp == null) {
      await _refreshNetworks();
      if (_selectedIp == null) {
        _toast('未检测到可用的 Wi-Fi 或热点局域网地址，请先连上 Wi-Fi 或打开热点。');
        return;
      }
    }
    final pwd = _requireAuth ? _passwordCtrl.text.trim() : '';
    if (_requireAuth && !RegExp(r'^[!-~]{4,64}$').hasMatch(pwd)) {
      _toast('密码需为 4 至 64 位英文或数字，不能包含空格。');
      return;
    }
    setState(() => _busy = true);
    try {
      final started = globalState.startTime;
      await LanShare.instance.start(
        InternetAddress(_selectedIp!),
        config.mixedPort,
        pwd,
        () =>
            !PersonalS5.active.value &&
            globalState.isStart &&
            globalState.startTime == started &&
            globalState.config.currentProfileId == profileId &&
            globalState.config.patchClashConfig.mode != Mode.direct &&
            globalState.config.patchClashConfig.mixedPort == config.mixedPort,
        requireAuth: _requireAuth,
        allowAllPorts: true,
        autoExpire: _durationMinutes > 0,
        duration:
            _durationMinutes > 0 ? Duration(minutes: _durationMinutes) : null,
      );
      _toast('Wi-Fi 共享已开启，可在同 Wi-Fi / 热点设备上填入代理地址。');
    } catch (_) {
      _toast('开启失败，请确认本机已连接 Wi-Fi 或热点，并允许防火墙放行。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _stop() {
    LanShare.instance.stop();
    _toast('已关闭 Wi-Fi 共享。');
  }

  String _remainText(DateTime? expiresAt) {
    if (expiresAt == null) return '随 VPN 断开自动关闭';
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return '即将关闭';
    final mins = left.inMinutes;
    final secs = left.inSeconds % 60;
    return '剩余 $mins 分 ${secs.toString().padLeft(2, '0')} 秒';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final isConnected =
        ref.watch(runTimeProvider.select((value) => value != null));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Wi-Fi 共享'),
        actions: [
          IconButton(
            tooltip: '刷新网卡地址',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadingNets ? null : _refreshNetworks,
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ValueListenableBuilder<LanShareSession?>(
              valueListenable: LanShare.instance.session,
              builder: (context, active, _) {
                final running = active != null;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    // 顶部主状态卡
                    CloudSurface(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: running
                                      ? c.primaryContainer
                                      : c.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Icon(
                                  running
                                      ? Icons.wifi_tethering_rounded
                                      : Icons.wifi_tethering_off_rounded,
                                  color: running
                                      ? c.primary
                                      : c.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      running ? '正在共享本机 VPN' : '共享给同 Wi-Fi / 热点设备',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.w700),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      running
                                          ? '${active.address} · ${_remainText(active.expiresAt)}'
                                          : isConnected
                                              ? '支持 HTTP / HTTPS / SOCKS5 全端口，iPhone、电视、游戏机均可使用'
                                              : '请先在首页连接跃连 VPN 后再开启',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: c.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: running
                                ? OutlinedButton.icon(
                                    icon: const Icon(Icons.stop_circle_outlined),
                                    label: const Text('停止 Wi-Fi 共享'),
                                    onPressed: _stop,
                                  )
                                : FilledButton.icon(
                                    icon: _busy
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.wifi_tethering_rounded),
                                    label: Text(_busy ? '开启中…' : '一键开启 Wi-Fi 共享'),
                                    onPressed:
                                        (_busy || !isConnected) ? null : _start,
                                  ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 运行中展示连接参数与一键复制
                    if (running) ...[
                      CloudSurface(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '其他设备填写参数',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const Spacer(),
                                ValueListenableBuilder<int>(
                                  valueListenable: LanShare.instance.activePeers,
                                  builder: (_, count, __) => Chip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text('活跃连接 $count'),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _CopyRow(
                              label: '服务器 IP',
                              value: active.host,
                              onCopy: () => _copy('服务器 IP', active.host),
                            ),
                            _CopyRow(
                              label: '代理端口（HTTP / SOCKS5 通用）',
                              value: '${active.port}',
                              onCopy: () => _copy('代理端口', '${active.port}'),
                            ),
                            if (active.hasAuth) ...[
                              _CopyRow(
                                label: '用户名',
                                value: active.username!,
                                onCopy: () => _copy('用户名', active.username!),
                              ),
                              _CopyRow(
                                label: '密码',
                                value: active.password!,
                                onCopy: () => _copy('密码', active.password!),
                              ),
                            ],
                            const Divider(height: 20),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ActionChip(
                                  avatar: const Icon(Icons.copy_rounded, size: 16),
                                  label: const Text('复制 HTTP 代理链接'),
                                  onPressed: () =>
                                      _copy('HTTP 代理', active.httpProxyUrl),
                                ),
                                ActionChip(
                                  avatar: const Icon(Icons.copy_rounded, size: 16),
                                  label: const Text('复制 SOCKS5 链接'),
                                  onPressed: () =>
                                      _copy('SOCKS5 代理', active.socksProxyUrl),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 共享选项设置（未开启时可调）
                    CloudSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '共享设置',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 10),
                          if (_loadingNets)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: LinearProgressIndicator(),
                            )
                          else if (_networks.isEmpty)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.wifi_off_rounded),
                              title: const Text('未检测到局域网 IP'),
                              subtitle: const Text('请连接 Wi-Fi 或开启个人热点后点右上角刷新'),
                            )
                          else
                            DropdownButtonFormField<String>(
                              value: _selectedIp,
                              decoration: const InputDecoration(
                                labelText: '共享网卡 / 局域网 IP',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: [
                                for (final n in _networks)
                                  DropdownMenuItem(
                                    value: n.address,
                                    child: Text(n.displayLabel),
                                  ),
                              ],
                              onChanged: running
                                  ? null
                                  : (v) => setState(() => _selectedIp = v),
                            ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<int>(
                            value: _durationMinutes,
                            decoration: const InputDecoration(
                              labelText: '自动关闭时长',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 0, child: Text('随 VPN 断开自动关闭（推荐）')),
                              DropdownMenuItem(value: 30, child: Text('30 分钟后关闭')),
                              DropdownMenuItem(value: 120, child: Text('2 小时后关闭')),
                            ],
                            onChanged: running
                                ? null
                                : (v) =>
                                    setState(() => _durationMinutes = v ?? 0),
                          ),
                          const SizedBox(height: 8),
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('启用代理密码认证'),
                            subtitle: Text(_requireAuth
                                ? '公共 Wi-Fi 推荐开启，用户名固定为 ${LanShare.defaultUsername}'
                                : '家庭 Wi-Fi 或个人热点免密码直接填 IP 和端口'),
                            value: _requireAuth,
                            onChanged: running
                                ? null
                                : (v) => setState(() => _requireAuth = v),
                          ),
                          if (_requireAuth) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _passwordCtrl,
                                    enabled: !running,
                                    decoration: const InputDecoration(
                                      labelText: '代理密码（4–64 位英文/数字）',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  tooltip: '随机生成新密码',
                                  onPressed: running
                                      ? null
                                      : () => setState(() => _passwordCtrl.text =
                                          LanShare.generatePin()),
                                  icon: const Icon(Icons.casino_outlined),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 分设备配置引导
                    CloudSurface(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
                            child: Text(
                              '其他设备怎么连？',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const ExpansionTile(
                            tilePadding: EdgeInsets.symmetric(horizontal: 4),
                            title: Text('iPhone / iPad'),
                            childrenPadding:
                                EdgeInsets.fromLTRB(4, 0, 4, 12),
                            children: [
                              Text(
                                '1. 两台设备连同一个 Wi-Fi（或连本机开启的个人热点）。\n'
                                '2. 打开「设置 → 无线局域网」，点当前 Wi-Fi 右侧的 ⓘ。\n'
                                '3. 拉到底部「配置代理 → 手动」，填入上方服务器 IP 和端口；若开启了密码则打开认证并填写用户名与密码，点存储即可。',
                                style: TextStyle(height: 1.55),
                              ),
                            ],
                          ),
                          const ExpansionTile(
                            tilePadding: EdgeInsets.symmetric(horizontal: 4),
                            title: Text('Android 手机 / 平板 / 电视盒子'),
                            childrenPadding:
                                EdgeInsets.fromLTRB(4, 0, 4, 12),
                            children: [
                              Text(
                                '1. 连上同一个 Wi-Fi 或本机热点。\n'
                                '2. 打开「设置 → WLAN」，点当前 Wi-Fi 详情（或长按修改网络）→「代理 → 手动」。\n'
                                '3. 代理主机名填上方服务器 IP，端口填上方端口，保存即生效。',
                                style: TextStyle(height: 1.55),
                              ),
                            ],
                          ),
                          const ExpansionTile(
                            tilePadding: EdgeInsets.symmetric(horizontal: 4),
                            title: Text('Windows / Mac / Switch / PS5'),
                            childrenPadding:
                                EdgeInsets.fromLTRB(4, 0, 4, 12),
                            children: [
                              Text(
                                '• Windows：设置 → 网络和 Internet → 代理 → 手动设置代理，填入 IP 和端口。\n'
                                '• Mac：系统设置 → 网络 → Wi-Fi → 详细信息 → 代理，勾选网页代理(HTTP)与安全网页代理(HTTPS)并填入 IP 和端口。\n'
                                '• Switch / PS5：在 Wi-Fi 设置里打开代理服务器，填入上方 IP 和端口（游戏机建议关闭密码认证）。',
                                style: TextStyle(height: 1.55),
                              ),
                            ],
                          ),
                          if (Platform.isWindows)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                              child: Text(
                                '提示：如果其他设备连不上 Windows 本机共享，请在 Windows 防火墙中允许「跃连 VPN」访问专用网络。',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: c.onSurfaceVariant),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _CopyRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onCopy;

  const _CopyRow({
    required this.label,
    required this.value,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: c.onSurfaceVariant)),
                SelectableText(
                  value,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFamily: 'JetBrainsMono',
                      ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '复制$label',
            icon: const Icon(Icons.copy_rounded, size: 19),
            onPressed: onCopy,
          ),
        ],
      ),
    );
  }
}

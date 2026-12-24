import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/lan_share.dart';
import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/common/windows_hotspot.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

class WifiSharePage extends ConsumerStatefulWidget {
  const WifiSharePage({super.key});

  @override
  ConsumerState<WifiSharePage> createState() => _WifiSharePageState();
}

class _WifiSharePageState extends ConsumerState<WifiSharePage> {
  // 局域网代理共享状态（三端通用）
  List<LanNetwork> _networks = const [];
  String? _selectedIp;
  bool _loadingNets = true;
  bool _busyProxy = false;
  bool _requireAuth = false;
  int _durationMinutes = 0; // 0 = 跟随 VPN 断开
  final _passwordCtrl = TextEditingController();

  // Windows 原生 Wi-Fi 热点状态（直接发真实可连接 Wi-Fi）
  final _ssidCtrl = TextEditingController(text: 'YueLian-WiFi');
  final _wifiPassCtrl = TextEditingController();
  bool _busyHotspot = false;
  bool _hideWifiPass = false;

  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _passwordCtrl.text = LanShare.generatePin();
    _wifiPassCtrl.text = WindowsHotspot.generatePassword();

    final activeProxy = LanShare.instance.session.value;
    if (activeProxy != null) {
      _selectedIp = activeProxy.host;
      _requireAuth = activeProxy.hasAuth;
      if (activeProxy.password != null) {
        _passwordCtrl.text = activeProxy.password!;
      }
    }

    final activeHotspot = WindowsHotspot.instance.session.value;
    if (activeHotspot != null) {
      _ssidCtrl.text = activeHotspot.ssid;
      _wifiPassCtrl.text = activeHotspot.password;
    }

    unawaited(WindowsHotspot.instance.loadPending());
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
    _ssidCtrl.dispose();
    _wifiPassCtrl.dispose();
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

  Future<void> _startHotspot() async {
    if (_busyHotspot) return;
    if (PersonalS5.active.value) {
      _toast('自带 S5 加速仅限本机使用，请先断开后再开启 Wi-Fi 热点。');
      return;
    }
    final config = ref.read(patchClashConfigProvider);
    final profileId = ref.read(currentProfileIdProvider);
    if (!globalState.isStart ||
        config.mode == Mode.direct ||
        profileId == null) {
      _toast('请先在首页连接跃连 VPN（非直连模式），再开启 Wi-Fi 热点。');
      return;
    }
    setState(() => _busyHotspot = true);
    try {
      final started = globalState.startTime;
      final tunEnabled = config.tun.enable;
      final s = await WindowsHotspot.instance.start(
        ssid: _ssidCtrl.text,
        password: _wifiPassCtrl.text,
        enableTransparentTun: tunEnabled,
        connected: () =>
            !PersonalS5.active.value &&
            globalState.isStart &&
            globalState.startTime == started &&
            globalState.config.currentProfileId == profileId &&
            globalState.config.patchClashConfig.mode != Mode.direct,
      );
      // 刷新网卡列表，方便用户在未开 TUN 时也可一键开启热点代理兜底
      unawaited(_refreshNetworks());
      if (s.transparentVpn) {
        _toast('Wi-Fi 热点「${s.ssid}」已开启，其他设备连上就能用。');
      } else {
        _toast('Wi-Fi 热点「${s.ssid}」已开启。${s.routingNote ?? ''}');
      }
    } on WindowsHotspotException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('开启 Wi-Fi 热点失败，请确认本机配有无线网卡且系统允许开启移动热点。');
    } finally {
      if (mounted) setState(() => _busyHotspot = false);
    }
  }

  Future<void> _stopHotspot() async {
    if (_busyHotspot) return;
    setState(() => _busyHotspot = true);
    try {
      final restored = await WindowsHotspot.instance.stop();
      _toast(restored
          ? '已关闭热点，并还原系统共享设置。'
          : '热点已关闭，系统共享设置还没有还原，请点「还原」。');
      unawaited(_refreshNetworks());
    } finally {
      if (mounted) setState(() => _busyHotspot = false);
    }
  }

  Future<void> _restoreSharing() async {
    if (_busyHotspot) return;
    setState(() => _busyHotspot = true);
    try {
      final ok = await WindowsHotspot.instance.restoreSharing();
      _toast(ok ? '系统共享设置已还原。' : '还没有还原，请在弹窗中点「是」后重试。');
    } finally {
      if (mounted) setState(() => _busyHotspot = false);
    }
  }

  Future<void> _startProxy() async {
    if (_busyProxy) return;
    if (PersonalS5.active.value) {
      _toast('自带 S5 加速仅限本机使用，请先断开后再开启手动共享。');
      return;
    }
    final config = ref.read(patchClashConfigProvider);
    final profileId = ref.read(currentProfileIdProvider);
    if (!globalState.isStart ||
        config.mode == Mode.direct ||
        profileId == null ||
        config.mixedPort <= 0) {
      _toast('请先连接跃连 VPN（非直连模式），再开启共享。');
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
    setState(() => _busyProxy = true);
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
      _toast('手动共享已开启，可在同 Wi-Fi / 热点设备上填入代理地址。');
    } catch (_) {
      _toast('开启失败，请确认本机已连接 Wi-Fi 或热点，并允许防火墙放行。');
    } finally {
      if (mounted) setState(() => _busyProxy = false);
    }
  }

  void _stopProxy() {
    LanShare.instance.stop();
    _toast('已关闭手动共享。');
  }

  String _remainText(DateTime? expiresAt) {
    if (expiresAt == null) return '随 VPN 断开自动关闭';
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return '即将关闭';
    final mins = left.inMinutes;
    final secs = left.inSeconds % 60;
    return '剩余 $mins 分 ${secs.toString().padLeft(2, '0')} 秒';
  }

  Widget _buildWindowsHotspotSection(
    BuildContext context,
    bool isConnected,
    bool tunEnabled,
  ) {
    final c = Theme.of(context).colorScheme;
    return ValueListenableBuilder<WindowsHotspotSession?>(
      valueListenable: WindowsHotspot.instance.session,
      builder: (context, active, _) {
        final running = active != null;
        return CloudSurface(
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
                      running ? Icons.wifi_rounded : Icons.wifi_tethering_rounded,
                      color: running ? c.primary : c.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          running ? 'Wi-Fi 热点已开启' : '开启 Wi-Fi 热点',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          running
                              ? (active.transparentVpn
                                  ? '热点设备已走 VPN · 已连设备 ${active.clientCount}/${active.maxClients}'
                                  : '热点设备还没有走 VPN · 已连设备 ${active.clientCount}/${active.maxClients}')
                              : !isConnected
                                  ? '请先在首页连接跃连 VPN'
                                  : tunEnabled
                                      ? '手机、电视、游戏机连上这个 Wi-Fi 就能用，不用另外设置'
                                      : '请先在首页打开「接管全部应用流量」，热点设备才会走 VPN',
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
              const SizedBox(height: 14),
              if (!running)
                ValueListenableBuilder<bool>(
                  valueListenable: WindowsHotspot.instance.restorePending,
                  builder: (context, pending, _) => !pending
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(children: [
                            const Expanded(
                                child: Text('上次热点的系统共享设置还没有还原。')),
                            TextButton(
                                onPressed:
                                    _busyHotspot ? null : _restoreSharing,
                                child: const Text('还原')),
                          ]),
                        ),
                ),
              if (!running) ...[
                TextField(
                  controller: _ssidCtrl,
                  enabled: !_busyHotspot,
                  decoration: const InputDecoration(
                    labelText: 'Wi-Fi 名称（SSID）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _wifiPassCtrl,
                        enabled: !_busyHotspot,
                        obscureText: _hideWifiPass,
                        decoration: InputDecoration(
                          labelText: 'Wi-Fi 密码（8–63 位）',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: IconButton(
                            icon: Icon(_hideWifiPass
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined),
                            onPressed: () =>
                                setState(() => _hideWifiPass = !_hideWifiPass),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: '随机生成密码',
                      onPressed: _busyHotspot
                          ? null
                          : () => setState(() => _wifiPassCtrl.text =
                              WindowsHotspot.generatePassword()),
                      icon: const Icon(Icons.casino_outlined),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: _busyHotspot
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.wifi_tethering_rounded),
                    label: Text(_busyHotspot
                        ? '正在创建 Wi-Fi 热点…'
                        : '开启热点'),
                    onPressed:
                        (_busyHotspot || !isConnected) ? null : _startHotspot,
                  ),
                ),
              ] else ...[
                // 扫码直连卡片
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.outlineVariant),
                    ),
                    child: QrImageView(
                      data: active.wifiQrPayload,
                      size: 168,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    '用 iPhone 或安卓相机扫码，直接连接此 Wi-Fi',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: c.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 10),
                _CopyRow(
                  label: 'Wi-Fi 名称',
                  value: active.ssid,
                  onCopy: () => _copy('Wi-Fi 名称', active.ssid),
                ),
                _CopyRow(
                  label: 'Wi-Fi 密码',
                  value: active.password,
                  onCopy: () => _copy('Wi-Fi 密码', active.password),
                ),
                if (active.routingNote != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    active.routingNote!,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: c.tertiary),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: Text(_busyHotspot ? '正在关闭…' : '关闭 Wi-Fi 热点'),
                    onPressed: _busyHotspot ? null : _stopHotspot,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final isConnected =
        ref.watch(runTimeProvider.select((value) => value != null));
    final tunEnabled =
        ref.watch(patchClashConfigProvider.select((p) => p.tun.enable));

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
                    // Windows 端：置顶「一键生成真实可连接 Wi-Fi 热点」
                    if (Platform.isWindows) ...[
                      _buildWindowsHotspotSection(
                          context, isConnected, tunEnabled),
                      const SizedBox(height: 14),
                    ],

                    // 局域网代理共享主状态卡（Android / macOS 主功能，Windows 备用）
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
                                      ? Icons.router_rounded
                                      : Icons.router_outlined,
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
                                      running
                                          ? '手动共享中'
                                          : Platform.isWindows
                                              ? '手动共享（同一 Wi-Fi 下的设备）'
                                              : '共享给同 Wi-Fi / 热点设备',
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
                          if (Platform.isAndroid) ...[
                            const SizedBox(height: 10),
                            Text(
                              '说明：未 Root 的安卓手机受系统限制无法直接把 VPN 写入系统个人热点，请打开手机个人热点或连同一 Wi-Fi 后开启下方共享，在另一台设备填入 IP 和端口即可。',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: c.onSurfaceVariant),
                            ),
                          ],
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: running
                                ? OutlinedButton.icon(
                                    icon: const Icon(Icons.stop_circle_outlined),
                                    label: const Text('停止手动共享'),
                                    onPressed: _stopProxy,
                                  )
                                : FilledButton.tonalIcon(
                                    icon: _busyProxy
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.router_rounded),
                                    label: Text(_busyProxy
                                        ? '开启中…'
                                        : '开启手动共享'),
                                    onPressed: (_busyProxy || !isConnected)
                                        ? null
                                        : _startProxy,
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

                    // 代理共享选项设置
                    CloudSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '手动共享设置',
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
                              subtitle: const Text('请连接 Wi-Fi 或开启热点后点右上角刷新'),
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
                              '其他设备怎么填写？',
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
                                '提示：如果其他设备连不上 Windows 代理端口，请在 Windows 防火墙中允许「跃连 VPN」访问专用网络。',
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

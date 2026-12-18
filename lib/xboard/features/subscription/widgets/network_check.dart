import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/diagnostics.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/services.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/providers/xboard_user_provider.dart';

class NetworkCheck extends ConsumerStatefulWidget {
  const NetworkCheck({super.key});
  @override
  ConsumerState<NetworkCheck> createState() => _NetworkCheckState();
}

class _NetworkCheckState extends ConsumerState<NetworkCheck> {
  static const green = Color(0xff009668);
  static const yellow = Color(0xffe5a111);
  static const red = Color(0xffdb4545);
  static const limit = Duration(seconds: 7);
  late Future<Diagnostics> _results;
  final _clients = <HttpClient>{};
  CancelToken? _token;
  bool _busy = false;
  String? _message;
  String? _copyStatus;

  @override
  void initState() {
    super.initState();
    _results = _run();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  void _cancel() {
    _token?.cancel();
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }

  Future<Diagnostics> _run() async {
    _cancel();
    _copyStatus = null;
    final token = _token = CancelToken();
    final active = globalState.isStart;
    final config = globalState.config.patchClashConfig;
    final client = HttpClient()..badCertificateCallback = null;
    final ai = HttpClient()..badCertificateCallback = null;
    _clients.addAll([client, ai]);
    if (active) {
      ai.findProxy = (_) => 'PROXY $localhost:${config.mixedPort}';
    }
    try {
      // Leave IPv6 on the OS route so a proxy cannot mask a bypass.
      final (info, v6, probes) = await (
        _ipv4(token),
        _ipv6(client).timeout(limit, onTimeout: () => IPv6Check.timeout),
        Future.wait(ServiceTarget.values.map((target) => _probe(ai, target))),
      ).wait;
      return Diagnostics(
        connected: active,
        mode: config.mode,
        ip: info?.ip,
        country: info?.countryCode,
        ipv6: v6 == IPv6Check.unavailable && (!active || info == null)
            ? IPv6Check.offline
            : v6,
        probes: probes,
      );
    } finally {
      for (final c in [client, ai]) {
        if (_clients.remove(c)) c.close(force: true);
      }
    }
  }

  Future<IpInfo?> _ipv4(CancelToken token) async {
    try {
      return await request
          .checkIp(cancelToken: token, ipv4Only: true)
          .timeout(limit, onTimeout: () {
        token.cancel();
        return null;
      });
    } catch (_) {
      return null;
    }
  }

  Future<IPv6Check> _ipv6(HttpClient client) async {
    try {
      final req = await client.getUrl(Uri.https('api6.ipify.org', '/'));
      req.followRedirects = false;
      final response = await req.close();
      if (response.statusCode == 200) {
        final ip = (await utf8.decoder.bind(response).join()).trim();
        if (InternetAddress.tryParse(ip)?.type == InternetAddressType.IPv6) {
          return IPv6Check.reachable;
        }
      }
      return IPv6Check.unknown;
    } on SocketException {
      return IPv6Check.unavailable;
    } catch (_) {
      return IPv6Check.unknown;
    }
  }

  Future<ServiceProbe> _probe(HttpClient client, ServiceTarget target) async {
    final watch = Stopwatch()..start();
    Future<int> status() async {
      final req = await client.getUrl(Uri.parse(target.url));
      req.followRedirects = false;
      return (await req.close()).statusCode;
    }

    try {
      final code = await status().timeout(limit);
      return ServiceProbe(target, watch.elapsedMilliseconds, code: code);
    } catch (error) {
      return ServiceProbe(target, watch.elapsedMilliseconds,
          timeout: error is TimeoutException);
    }
  }

  Future<void> _copy(Diagnostics result) async {
    try {
      await Clipboard.setData(
          ClipboardData(text: result.report(globalState.packageInfo.version)));
      if (mounted) setState(() => _copyStatus = '已复制，可直接发给在线客服');
    } catch (_) {
      if (mounted) setState(() => _copyStatus = '复制失败，请重试');
    }
  }

  Widget _badge(String label, String detail, Outcome outcome) {
    final color = switch (outcome) {
      Outcome.good => green,
      Outcome.uncertain => yellow,
      Outcome.failed => red,
    };
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(flex: 2, child: Text(label)),
          Flexible(
              flex: 3,
              child: Container(
                  decoration: BoxDecoration(
                      color: color.withValues(alpha: .13),
                      borderRadius: BorderRadius.circular(12)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.circle, color: color, size: 10),
                    const SizedBox(width: 6),
                    Flexible(
                        child:
                            Text(detail, style: const TextStyle(fontSize: 12))),
                  ]))),
        ]));
  }

  Future<void> _repair(bool reconnect) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (reconnect) {
        final ok = await switchConnection(context, reconnect: true);
        _message = ok ? '已重新连接' : '连接未完成，请检查权限或更换节点';
      } else {
        await ref.read(xboardUserProvider.notifier).refreshSubscriptionInfo();
        if (!mounted) return;
        final user = ref.read(xboardUserProvider);
        _message = user.errorMessage == null && user.subscriptionInfo != null
            ? '已请求刷新订阅'
            : '订阅刷新失败，请检查登录状态';
      }
    } catch (_) {
      _message = '操作失败，请稍后再试';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _results = _run();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('网络体检'),
        scrollable: true,
        content: SizedBox(
            width: 390,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!globalState.isStart) const Text('当前未连接，结果仅反映本机网络。'),
              FutureBuilder(
                  future: _results,
                  builder: (_, snapshot) {
                    if (snapshot.hasError) return const Text('检测未完成，请重试');
                    if (snapshot.connectionState != ConnectionState.done ||
                        _busy) {
                      return const Padding(
                          padding: EdgeInsets.all(20),
                          child: LinearProgressIndicator());
                    }
                    final results = snapshot.requireData;
                    return Column(children: [
                      _badge(
                          '出口 IPv4 · 地区',
                          results.exit,
                          results.ip == null
                              ? Outcome.uncertain
                              : Outcome.good),
                      _badge(
                          'IPv6 旁路', results.ipv6.label, results.ipv6.outcome),
                      const Divider(),
                      Text('AI & 流媒体连通检测',
                          style: Theme.of(context).textTheme.titleMedium),
                      for (final probe in results.probes)
                        _badge(
                            probe.target.label, probe.summary, probe.outcome),
                      const Text('可达仅表示服务有响应，不保证账号、地区或播放权限。'),
                    ]);
                  }),
              const Text('单次检测无法排除所有泄露。IPv6 可达也可能来自隧道出口。'),
              const Divider(),
              const _TrafficRanking(),
              if (_message != null) Text(_message!),
              Wrap(spacing: 8, children: [
                OutlinedButton(
                    onPressed: _busy ? null : () => _repair(false),
                    child: const Text('刷新订阅')),
                FilledButton(
                    onPressed: _busy ? null : () => _repair(true),
                    child: const Text('重新连接')),
              ]),
            ])),
        actions: [
          FutureBuilder(
              future: _results,
              builder: (_, snapshot) => TextButton.icon(
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: !_busy &&
                          snapshot.hasData &&
                          snapshot.connectionState == ConnectionState.done
                      ? () => _copy(snapshot.requireData)
                      : null,
                  label: Text(_copyStatus ?? '复制脱敏诊断报告'))),
          TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _message = null;
                        _results = _run();
                      }),
              child: const Text('重新检测')),
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        ],
      );
}

class _TrafficRanking extends ConsumerWidget {
  const _TrafficRanking();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(totalTrafficProvider);
    final top = globalState.appController.hostTraffic.top;
    return Column(children: [
      Text('本次流量排行（Top 10）', style: Theme.of(context).textTheme.titleMedium),
      const Text('按上传和下载总量排序。基于活跃连接采样，可能遗漏短连接。'),
      if (top.isEmpty) const Text('暂无本次连接记录'),
      for (final entry in top)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Expanded(child: Text(entry.key, overflow: TextOverflow.ellipsis)),
              Text(TrafficValue(value: entry.value).show),
            ])),
    ]);
  }
}

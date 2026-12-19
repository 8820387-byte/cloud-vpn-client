import 'dart:async';
import 'package:flutter/material.dart';
import 'pair_page.dart';
import '../shared/widgets/cloud_design.dart';
import 'session_service.dart';

class SessionPage extends StatefulWidget {
  const SessionPage({super.key, this.client});
  final SessionService? client;
  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  late final _client = widget.client ?? SessionService();
  List<LoginSession> _sessions = [];
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const DevicePairPage()));
    if (mounted) await _load();
  }

  Future<void> _load({LoginSession? remove}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _sessions =
          remove == null ? await _client.list() : await _client.remove(remove);
    } catch (e) {
      _sessions = [];
      _error = e is SessionFailure ? e.message : '无法核对登录记录，请稍后刷新。';
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _stamp(DateTime? dt) =>
      dt == null ? '时间未知' : dt.toLocal().toString().substring(0, 16);
  Future<void> _confirm(LoginSession row) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('退出这次登录？'),
                content: Text(
                    '登录时间 ${_stamp(row.created)}。\n退出后该会话需重新登录。部分版本无法识别本机，可能退出当前账户。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('确认退出')),
                ]));
    if (mounted && yes == true && _sessions.contains(row)) {
      await _load(remove: row);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('登录设备'), actions: [
        IconButton(
            tooltip: '刷新',
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh_rounded))
      ]),
      body: SafeArea(
          child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    if (allowLoginQr) ...[
                      CloudSurface(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text('在手机上登录',
                                style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 6),
                            const Text('扫码后需在这里核对数字并确认。'),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                                onPressed:
                                    _busy || _error != null ? null : _pair,
                                icon: const Icon(Icons.qr_code_rounded),
                                label: const Text('生成配对二维码')),
                          ])),
                      const SizedBox(height: 16),
                    ],
                    const Text('仅列出有效登录记录。同一台设备可能有多条记录，时间为本地时间。'),
                    const SizedBox(height: 12),
                    if (_busy) const LinearProgressIndicator(),
                    if (_error != null)
                      Text(_error!)
                    else if (_sessions.isEmpty && !_busy)
                      const Text('暂无有效登录记录'),
                    for (final row in _sessions)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: CloudSurface(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text(row.current ? '当前登录' : '登录记录 #${row.id}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                Text('登录时间  ${_stamp(row.created)}'),
                                Text(row.lastSeen == null
                                    ? '暂无使用记录'
                                    : '最近使用  ${_stamp(row.lastSeen)}'),
                                if (!row.current)
                                  Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton(
                                          onPressed: _busy
                                              ? null
                                              : () => _confirm(row),
                                          child: const Text('退出此登录')))
                              ])))
                  ])))));
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../shared/widgets/cloud_design.dart';
import 'session_service.dart';

class SessionPage extends StatefulWidget {
  const SessionPage({super.key, this.client});
  final SessionService? client;
  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> with WidgetsBindingObserver {
  late final _client = widget.client ?? SessionService();
  List<LoginSession> _sessions = [];
  bool _busy = false;
  String? _error, _qr;
  int _remaining = 0, _revision = 0;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revision++;
    _timer?.cancel();
    _client.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _hide();
    }
  }

  void _hide() {
    _revision++;
    _timer?.cancel();
    if (mounted && _qr != null) {
      setState(() => _qr = null);
    }
  }

  Future<void> _load({LoginSession? remove, bool scan = false}) async {
    if (_busy) {
      return;
    }
    _hide();
    final revision = _revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (scan) {
        final watch = Stopwatch()..start();
        final link = await _client.link();
        if (!mounted || revision != _revision) {
          return;
        }
        void tick() {
          final remaining = 45 - watch.elapsed.inSeconds;
          if (remaining <= 0) {
            _hide();
            return;
          }
          setState(() {
            _qr = link;
            _remaining = remaining;
          });
        }

        _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
        tick();
      } else {
        _sessions = remove == null
            ? await _client.list()
            : await _client.remove(remove);
      }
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
                          child: Column(children: [
                        const Text('用手机相机扫码登录网页版。请勿截图或转发，看到二维码的人可以登录你的账户。'),
                        const SizedBox(height: 12),
                        if (_qr != null) ...[
                          ExcludeSemantics(
                              child: QrImageView(
                                  data: _qr!,
                                  size: 216,
                                  padding: const EdgeInsets.all(14),
                                  backgroundColor: Colors.white)),
                          TextButton(
                              onPressed: _hide,
                              child: Text('隐藏二维码（$_remaining 秒后自动隐藏）')),
                          const Text('隐藏后，已生成的登录码在服务器上最多仍可使用 60 秒。')
                        ] else
                          FilledButton.icon(
                              onPressed: _busy ? null : () => _load(scan: true),
                              icon: const Icon(Icons.qr_code),
                              label: const Text('生成一次性登录码'))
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

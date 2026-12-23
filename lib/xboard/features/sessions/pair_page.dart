import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'pair_api.dart';

class DevicePairPage extends StatefulWidget {
  const DevicePairPage({super.key, this.phone = false, this.api});
  final bool phone;
  final PairApi? api;
  @override
  State<DevicePairPage> createState() => _PairState();
}

class _PairState extends State<DevicePairPage> with WidgetsBindingObserver {
  late final api = widget.api ?? PairApi();
  final watch = Stopwatch();
  Timer? tick;
  String? id, receipt, digits, error;
  bool busy = false, done = false, closed = false, approved = false;
  int remaining = 90;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.phone) unawaited(_run('start'));
  }

  void _finish() {
    if (closed) return;
    closed = true;
    tick?.cancel();
    if (!widget.phone && id != null && !approved) {
      unawaited(api.cancel(id!));
    } else {
      api.close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _finish();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || closed || done) return;
    // The Android camera permission dialog can temporarily cover the app.
    if (widget.phone && id == null) return;
    if (!widget.phone ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _fail('配对窗口已关闭，请重新扫码。');
    }
  }

  void _fail(String message) {
    if (!mounted || closed) return;
    _finish();
    setState(() {
      error = message;
      digits = null;
      id = null;
    });
  }

  void _timer() {
    watch.start();
    tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || closed || done) return;
      final left = 90 - watch.elapsed.inSeconds;
      if (left <= 0) {
        _fail('二维码已过期，请重新生成。');
        return;
      }
      setState(() => remaining = left);
      if (!busy && left.isEven && (widget.phone || digits == null)) {
        unawaited(_run(widget.phone ? 'redeem' : 'poll'));
      }
    });
  }

  Future<void> _run(String action) async {
    if (!mounted || busy || closed) return;
    setState(() => busy = true);
    try {
      final result = await api.send(action, {
        if (id != null) 'id': id!,
        if (action == 'approve') 'digits': digits!,
        if (action == 'redeem') 'receipt': receipt!,
      });
      if (!mounted || closed) return;
      switch (action) {
        case 'start':
          id = pairHandle(result['id']);
          _timer();
        case 'claim':
          receipt = pairHandle(result['receipt']);
          digits = pairDigits(result['digits']);
          _timer();
        case 'poll':
          if (result['state'] == 'claimed') {
            digits = pairDigits(result['digits']);
          } else if (result['state'] != 'open') {
            throw const PairFailure();
          }
        case 'approve':
          if (result['state'] != 'approved') throw const PairFailure();
          approved = true;
          done = true;
          _finish();
        case 'redeem':
          if (result['state'] == 'done') {
            final session = pairSession(result['session']);
            done = true;
            _finish();
            if (mounted && ModalRoute.of(context)?.isCurrent == true) {
              Navigator.of(context).pop(session);
            }
          } else if (result['state'] != 'waiting') {
            throw const PairFailure();
          }
      }
    } catch (e) {
      _fail(e is PairFailure ? e.message : '无法完成配对，请检查网络。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _scan(BarcodeCapture capture) {
    if (closed || id != null || busy || capture.barcodes.length != 1) return;
    try {
      id = scanPairCode(capture.barcodes.single.rawValue);
      unawaited(_run('claim'));
    } on PairFailure catch (e) {
      _fail(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
        appBar: AppBar(title: Text(widget.phone ? '扫码登录' : '连接新设备')),
        body: SafeArea(
            child: Center(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(22),
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 390),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          if (error != null) ...[
                            Icon(Icons.link_off_rounded,
                                size: 44, color: theme.colorScheme.error),
                            const SizedBox(height: 14),
                            Text(error!, textAlign: TextAlign.center),
                          ] else if (done) ...[
                            Icon(Icons.check_circle_outline_rounded,
                                size: 54, color: theme.colorScheme.primary),
                            const SizedBox(height: 14),
                            const Text('已确认，请在手机上查看登录结果。'),
                          ] else if (digits != null) ...[
                            Text('核对两台设备上的数字',
                                style: theme.textTheme.titleLarge),
                            const SizedBox(height: 20),
                            Container(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 18, horizontal: 22),
                                decoration: BoxDecoration(
                                    color: theme.colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(25)),
                                child: Text(
                                    '${digits!.substring(0, 3)} ${digits!.substring(3)}',
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 3,
                                            color: theme.colorScheme
                                                .onPrimaryContainer))),
                            const SizedBox(height: 18),
                            Text(
                                widget.phone
                                    ? '请在已登录的设备上核对并确认。'
                                    : '确认后，这台手机可以使用你的账户和订阅。若数字不同或并非本人操作，请取消。',
                                textAlign: TextAlign.center),
                            if (!widget.phone) ...[
                              const SizedBox(height: 22),
                              FilledButton.icon(
                                  onPressed:
                                      busy ? null : () => _run('approve'),
                                  icon: const Icon(Icons.check_rounded),
                                  label: const Text('数字一致，允许登录')),
                            ],
                          ] else if (widget.phone && id == null) ...[
                            ClipRRect(
                                borderRadius: BorderRadius.circular(26),
                                child: AspectRatio(
                                    aspectRatio: 1,
                                    child: MobileScanner(onDetect: _scan))),
                            const SizedBox(height: 18),
                            const Text('扫描另一台设备上「登录设备」里的二维码。仅扫描你自己的设备。',
                                textAlign: TextAlign.center),
                          ] else if (!widget.phone && id != null) ...[
                            Text('用跃连 VPN 手机端扫码',
                                style: theme.textTheme.titleLarge),
                            const SizedBox(height: 16),
                            DecoratedBox(
                                decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(24)),
                                child: ExcludeSemantics(
                                    child: QrImageView(
                                        data: '$pairPrefix$id',
                                        size: 228,
                                        padding: const EdgeInsets.all(20)))),
                            const SizedBox(height: 16),
                            const Text('打开手机登录页，选择「扫码登录」。请勿截图或转发。',
                                textAlign: TextAlign.center),
                          ] else
                            const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          if (!closed && !widget.phone)
                            Text('剩余 $remaining 秒',
                                style: theme.textTheme.bodySmall),
                          const SizedBox(height: 8),
                          TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child:
                                  Text(error != null || done ? '返回' : '取消配对')),
                        ]))))));
  }
}

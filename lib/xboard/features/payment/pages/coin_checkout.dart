import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../online_support/online_support.dart';
import '../../shared/customer_api.dart';
import '../../shared/widgets/cloud_design.dart';
import '../models/coin_invoice.dart';

class CoinCheckout extends StatefulWidget {
  final CoinOrder order;
  final Future<Invoice> Function()? query;
  const CoinCheckout({super.key, required this.order, this.query});

  static Future<bool?> show(BuildContext context, CoinOrder order) =>
      showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 480),
        builder: (_) => CoinCheckout(order: order),
      );
  @override
  State<CoinCheckout> createState() => _CoinCheckoutState();
}

class _CoinCheckoutState extends State<CoinCheckout>
    with WidgetsBindingObserver {
  final _api = CustomerApi();
  final _elapsed = Stopwatch();
  Timer? _loop, _feedback;
  Invoice _data = const Invoice(InvoiceState.loading);
  Invoice? _first;
  bool _checking = false,
      _foreground = true,
      _detected = false,
      _elapsedInvoice = false;
  String? _copied;
  String? _manual;
  int _until = 0, _time = 0;
  DateTime _next = DateTime.now();
  CoinNetwork get network => widget.order.network;
  bool get _current => ModalRoute.of(context)?.isCurrent == true;
  InvoiceState get _state => _data.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loop = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _refresh();
  }

  @override
  void dispose() {
    _loop?.cancel();
    _feedback?.cancel();
    _api.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _tick(force: true);
  }

  void _tick({bool force = false}) {
    if (!mounted || !_foreground || !_current) return;
    if (_state == InvoiceState.paid) {
      Navigator.pop(context, true);
      return;
    }
    if ([
      InvoiceState.canceled,
      InvoiceState.invalid,
      InvoiceState.signedOut,
    ].contains(_state)) {
      return;
    }
    if (_state == InvoiceState.waiting) {
      final left = _until - _elapsed.elapsed.inSeconds;
      if (left != _time) {
        setState(() {
          _time = left;
          if (left <= 0) {
            _elapsedInvoice = true;
            _data = const Invoice(InvoiceState.expired);
          }
        });
      }
    }
    if (force || DateTime.now().isAfter(_next)) _refresh();
  }

  Future<void> _refresh({bool manual = false}) async {
    if (_checking || !mounted) return;
    setState(() {
      _checking = true;
      if (manual) _manual = null;
    });
    Invoice next;
    try {
      next = await (widget.query?.call() ?? widget.order.load(_api));
    } on SessionChanged {
      next = const Invoice(InvoiceState.signedOut);
    } catch (_) {
      next = const Invoice(InvoiceState.offline);
    }
    if (!mounted) return;
    if (next.state == InvoiceState.confirming) _detected = true;
    if (next.state == InvoiceState.expired) _elapsedInvoice = true;
    if (next.state == InvoiceState.waiting) {
      if (_detected) {
        next = const Invoice(InvoiceState.confirming);
      } else if (_elapsedInvoice) {
        next = const Invoice(InvoiceState.expired);
      } else if (_first != null && !next.sameAs(_first!)) {
        next = const Invoice(InvoiceState.invalid);
      } else {
        _first ??= next;
        final limit = next.remaining + _elapsed.elapsed.inSeconds;
        if (_until == 0 || limit < _until) _until = limit;
        _elapsed.start();
        _time = _until - _elapsed.elapsed.inSeconds;
        if (_time <= 0) {
          _elapsedInvoice = true;
          next = const Invoice(InvoiceState.expired);
        }
      }
    }
    _next = DateTime.now().add(
      Duration(seconds: next.state == InvoiceState.waiting ? 4 : 8),
    );
    if (manual && next.state == InvoiceState.waiting) _manual = '暂未到账，请勿重复转账';
    setState(() {
      _data = next;
      _checking = false;
    });
  }

  Future<void> _copy(String value) async {
    if (_state != InvoiceState.waiting ||
        _elapsed.elapsed.inSeconds >= _until) {
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted) return;
      setState(() => _copied = value);
      _feedback?.cancel();
      _feedback = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _copied = null);
      });
    } catch (_) {
      if (mounted) setState(() => _manual = '复制失败，请长按内容手动复制');
    }
  }

  Future<void> _support() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OnlineSupportPage(
          subject: '付款咨询',
          orderNumber: widget.order.number,
          messageHint: '请描述遇到的付款问题。',
        ),
      ),
    );
    if (mounted) _tick(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = cloudTheme(Theme.of(context)), colors = theme.colorScheme;
    final accent = network == CoinNetwork.tron
        ? const Color(0xff128669)
        : const Color(0xff2464dc);
    final waiting = _state == InvoiceState.waiting;
    final terminal = [
      InvoiceState.invalid,
      InvoiceState.canceled,
      InvoiceState.signedOut,
      InvoiceState.paid,
    ].contains(_state);
    final message = switch (_state) {
      InvoiceState.loading => '正在核对订单…',
      InvoiceState.waiting => '自动查询到账',
      InvoiceState.confirming => '已检测到付款，正在等待订单确认。请勿重复转账。',
      InvoiceState.paid => '付款成功，正在刷新套餐',
      InvoiceState.expired => '付款时间已结束，请勿继续转账。已付款可查询到账状态或联系客服。',
      InvoiceState.canceled => '此订单已关闭，请勿转账。',
      InvoiceState.invalid => '付款信息已变化，暂时无法核对。请勿转账，先查看订单。',
      InvoiceState.offline => '暂时无法查询订单。请稍后重试，已付款请勿重复转账。',
      InvoiceState.signedOut => '登录状态已变化，请重新打开订单。',
    };
    Widget copy(String text, String label) => TextButton.icon(
          onPressed: () => _copy(text),
          icon: Icon(
            _copied == text ? Icons.check_rounded : Icons.copy_rounded,
            size: 15,
          ),
          label: Text(_copied == text ? '已复制' : label),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            visualDensity: VisualDensity.compact,
          ),
        );
    return Theme(
      data: theme,
      child: Material(
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.outlineVariant,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      onPressed: () =>
                          Navigator.pop(context, _state == InvoiceState.paid),
                      tooltip: '关闭付款窗口',
                      icon: const Icon(Icons.close_rounded),
                    ),
                    Expanded(
                      child: Text(
                        '${network.symbol} 扫码支付',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '咨询这笔订单',
                      icon: const Icon(Icons.headset_mic_outlined),
                      onPressed: _support,
                    ),
                  ],
                ),
                if (waiting) ...[
                  Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 5,
                        ),
                        child: Text(
                          network.name,
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.brightness == Brightness.dark
                                ? colors.onSurface
                                : accent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 9),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    children: [
                      SelectableText(
                        _data.amount,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(network.symbol, style: theme.textTheme.titleSmall),
                      copy(_data.amount, '复制金额'),
                    ],
                  ),
                  Text(
                    '订单金额  ¥${(_data.cents / 100).toStringAsFixed(2)}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xffe3e7ef)),
                      ),
                      child: QrImageView(
                        data: _data.address,
                        size: 190,
                        padding: const EdgeInsets.all(19),
                        semanticsLabel: '收款地址二维码',
                        backgroundColor: Colors.white,
                        errorStateBuilder: (_, __) => const Center(
                          child: Text(
                            '请复制下方地址',
                            style: TextStyle(color: Colors.black),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '收款地址',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              copy(_data.address, '复制地址'),
                            ],
                          ),
                          SelectableText(
                            _data.address,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              letterSpacing: .2,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '仅限 ${network.title}。扫码后请填写上方金额，确保实际到账金额一致。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      height: 1.55,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '$message   ·   ${(_time ~/ 60).toString().padLeft(2, '0')}:${(_time % 60).toString().padLeft(2, '0')}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_manual != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _manual!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ] else ...[
                  const SizedBox(height: 24),
                  if (_state == InvoiceState.loading)
                    const Center(child: CircularProgressIndicator())
                  else
                    Icon(
                      _state == InvoiceState.paid
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded,
                      size: 42,
                      color: colors.primary,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 12,
                    ),
                    child: Text(message, textAlign: TextAlign.center),
                  ),
                ],
                if (_state != InvoiceState.loading) ...[
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: terminal
                        ? () => Navigator.pop(
                              context,
                              _state == InvoiceState.paid,
                            )
                        : _checking
                            ? null
                            : () => _refresh(manual: true),
                    child: Text(
                      terminal
                          ? '返回订单'
                          : waiting
                              ? '我已转账，查询到账'
                              : '重新查询',
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _support,
                    icon: const Icon(Icons.headset_mic_outlined, size: 17),
                    label: const Text('咨询这笔订单'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

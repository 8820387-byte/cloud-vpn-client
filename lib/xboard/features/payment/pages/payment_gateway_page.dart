import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:flutter/material.dart';
import '../models/checkout_options.dart';
import '../widgets/alipay_checkout.dart';
import '../../online_support/online_support.dart';

class PaymentGatewayPage extends StatefulWidget {
  final String paymentUrl;
  final String tradeNo;
  final String? methodName;
  final double? amount;

  const PaymentGatewayPage({
    super.key,
    required this.paymentUrl,
    required this.tradeNo,
    this.methodName,
    this.amount,
  });

  @override
  State<PaymentGatewayPage> createState() => _PaymentGatewayPageState();
}

class _PaymentGatewayPageState extends State<PaymentGatewayPage>
    with WidgetsBindingObserver {
  bool _recheck = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_status == 3) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
      return;
    }
    if (isFinalOrder(_status)) return;
    if (_checking) {
      _recheck = true;
    } else {
      _check();
    }
  }

  Timer? _timer;
  bool _resolving = false;
  bool _checking = false;
  String? _qrText;
  String? _qrImage;
  String? _link;
  String? _exactAmount;
  int? _status;
  bool _queryFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _link = secureLink(widget.paymentUrl);
    if (_link != null && isCloudGateway(_link!)) {
      _resolving = true;
      _resolve(_link!);
    } else {
      _qrText = widget.paymentUrl;
    }
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  // Resolve only Cloud's own pay URL, without credentials or redirects.
  Future<void> _resolve(String link) async {
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 16),
        followRedirects: false,
      ),
    )..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final http = HttpClient();
          http.badCertificateCallback = null;
          return http;
        },
      );
    try {
      final response = await client.post<Map<String, dynamic>>(
        'https://cloud.ihezu.me/buy/api/epay/resolve',
        data: {'url': link},
      );
      if (!mounted) return;
      final data = response.data;
      if (data != null && data['ok'] == true) {
        final amount = data['amount']?.toString();
        if (amount != null && RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(amount)) {
          _exactAmount = amount;
        }
        _qrText = data['qr_text']?.toString();
        _qrImage = secureLink(data['qr_img']?.toString());
        final redirected = secureLink(data['pay_url']?.toString());
        if (redirected != null && isCloudGateway(redirected)) {
          _link = redirected;
        }
      }
    } catch (_) {
      // Keep the original checkout URL as a locally rendered QR code.
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _check() async {
    if (!mounted || _checking) return;
    _timer?.cancel();
    setState(() => _checking = true);
    int? result;
    try {
      final order = await XBoardSDK.getOrderByTradeNo(widget.tradeNo);
      result = order?.status;
      if (result == null) {
        final check = await XBoardSDK.payment.checkOrderStatus(widget.tradeNo);
        final status = check.data;
        if (check.success && status != null) {
          if (status.isSuccess) result = 3;
          if (status.isPending) result = 0;
          if (status.isCanceled) result = 2;
        }
      }
    } catch (_) {
      // Leave any confirmed state intact until a successful recheck.
    }
    if (!mounted) return;
    setState(() {
      _status = result ?? _status;
      _queryFailed = result == null;
      _checking = false;
    });
    // The purchase page handles the success notice and subscription refresh.
    if (_status == 3 && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (isFinalOrder(_status)) return;
    if (_recheck) {
      _recheck = false;
      return _check();
    }
    _timer = Timer(const Duration(seconds: 5), _check);
  }

  Future<void> _openSupport() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OnlineSupportPage(
          subject: '付款咨询',
          orderNumber: widget.tradeNo,
        ),
      ),
    );
    if (!mounted) return;
    // 在客服页期间若已支付成功，返回收银台后立即回传结果以刷新套餐
    if (_status == 3) {
      Navigator.of(context).pop(true);
    } else if (!isFinalOrder(_status)) {
      _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paid = _status == 3;
    final terminal = isFinalOrder(_status);
    final amount = _exactAmount ?? widget.amount?.toStringAsFixed(2);
    final status = switch (_status) {
      1 => '已付款，正在开通',
      2 => '订单已取消',
      3 => '支付成功',
      4 => '订单已折抵',
      _ => widget.paymentUrl.isEmpty ? '正在核实订单状态' : '等待支付',
    };
    return PopScope<bool>(
      canPop: !paid,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && paid) Navigator.of(context).pop(true);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('收银台'),
          actions: [
            IconButton(
              tooltip: '咨询这笔订单',
              icon: const Icon(Icons.headset_mic_outlined),
              onPressed: _openSupport,
            ),
          ],
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      children: [
                        Icon(
                          paid
                              ? Icons.check_circle_outline
                              : Icons.receipt_long_outlined,
                          color: theme.colorScheme.primary,
                          size: 34,
                        ),
                        const SizedBox(height: 10),
                        Text(status, style: theme.textTheme.titleLarge),
                        if (amount != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            '¥$amount',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                        if (!terminal &&
                            _status != 1 &&
                            widget.paymentUrl.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          if (_resolving) ...[
                            const CircularProgressIndicator(),
                            const SizedBox(height: 12),
                            const Text('正在获取支付宝付款码…'),
                          ] else
                            AlipayCheckout(
                              key: ValueKey((_qrText, _link)),
                              method: widget.methodName,
                              qrText: _qrText,
                              qrImage: _qrImage,
                              payUrl: _link,
                            ),
                        ],
                        const SizedBox(height: 16),
                        SelectableText(
                          '订单号 ${widget.tradeNo}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (_queryFailed)
                          const Padding(
                            padding: EdgeInsets.only(top: 10),
                            child: Text('暂时无法确认支付结果，请勿重复付款。'),
                          ),
                        const SizedBox(height: 14),
                        if (!terminal)
                          FilledButton(
                            onPressed: _checking ? null : _check,
                            child: Text(_checking ? '查询中…' : '刷新支付状态'),
                          )
                        else
                          FilledButton(
                            onPressed: () => Navigator.of(context).pop(paid),
                            child: Text(paid ? '完成并刷新订阅' : '返回套餐'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

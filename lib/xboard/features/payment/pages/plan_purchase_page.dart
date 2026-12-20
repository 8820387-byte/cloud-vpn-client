import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/checkout_options.dart';
import '../models/plan_options.dart';
import 'payment_gateway_page.dart';
import 'coin_checkout.dart';
import '../models/coin_invoice.dart';
import '../../online_support/online_support.dart';

class PlanPurchasePage extends ConsumerStatefulWidget {
  final PlanData plan;
  final PlanCategory? category;

  const PlanPurchasePage({super.key, required this.plan, this.category});

  @override
  ConsumerState<PlanPurchasePage> createState() => _PlanPurchasePageState();
}

class _PlanPurchasePageState extends ConsumerState<PlanPurchasePage> {
  final _coupon = TextEditingController();
  late final List<PlanOption> _options;
  PlanOption? _selection;
  List<PaymentMethodData> _methods = [];
  PaymentMethodData? _method;
  String? _tradeNo;
  OrderData? _order;
  OrderData? _pending;
  String? _message;
  double? _balance;
  bool _busy = true;
  bool _couponValid = false;
  bool get _hasOrder => _tradeNo != null;

  String _money(double value) => '¥${value.toStringAsFixed(2)}';

  @override
  void initState() {
    super.initState();
    _options = widget.plan.options
        .where(
          (option) =>
              widget.category == null || option.category == widget.category,
        )
        .toList()
      ..sort((a, b) => a.price.compareTo(b.price));
    _selection = _options.firstOrNull;
    _load();
  }

  @override
  void dispose() {
    _coupon.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await Future.wait([
        XBoardSDK.getUserInfo().then((user) {
          _balance = user?.balanceInYuan;
        }),
        XBoardSDK.getPaymentMethods().then((methods) {
          _methods =
              methods.where((m) => m.isAvailable && m.id.isNotEmpty).toList();
        }),
        XBoardSDK.getOrders().then((orders) {
          _pending = orders
              .where((o) => o.status == 0 && isTradeNo(o.tradeNo))
              .firstOrNull;
        }),
      ]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCoupon() async {
    final code = _coupon.text.trim();
    if (_busy || code.isEmpty || _hasOrder) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final valid = await XBoardSDK.checkCoupon(
      code: code,
      planId: widget.plan.id,
    );
    if (!mounted) return;
    setState(() {
      _couponValid = valid && _coupon.text.trim() == code;
      _busy = false;
      if (!_couponValid) _message = '优惠码无法验证，请检查或清空后再试。';
    });
  }

  Future<void> _create() async {
    final selection = _selection;
    if (_busy || _hasOrder || selection == null || _pending != null) return;
    final coupon = _coupon.text.trim();
    if (coupon.isNotEmpty && !_couponValid) {
      setState(() => _message = '请先验证优惠码，或将它清空。');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await XBoardSDK.order.createOrder(
        planId: widget.plan.id,
        period: selection.period,
        couponCode: coupon.isEmpty ? null : coupon,
      );
      final trade = response.data;
      if (!response.success || !isTradeNo(trade)) {
        throw const FormatException();
      }
      _tradeNo = trade;
      await _readOrder();
    } catch (_) {
      // If the response was lost, look up the server's order before any retry.
      final orders = await XBoardSDK.getOrders();
      _pending = orders
          .where((o) => o.status == 0 && isTradeNo(o.tradeNo))
          .firstOrNull;
      _message = '订单未确认，请先核对待支付订单。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readOrder() async {
    final trade = _tradeNo;
    if (trade == null) return;
    final order = await XBoardSDK.getOrderByTradeNo(trade);
    if (!mounted) return;
    if (order == null ||
        order.tradeNo != trade ||
        order.planId != widget.plan.id ||
        checkoutPeriod(order.period) != _selection?.period ||
        order.totalAmount == null ||
        !order.totalAmount!.isFinite ||
        order.totalAmount! < 0) {
      _order = null;
      _message = '暂时无法核对订单，请刷新。请勿重复下单。';
      return;
    }
    _order = order;
    if (order.status == 3) {
      await _finish();
    } else if (order.status != 0) {
      _message = switch (order.status) {
        1 => '已付款，正在开通，请稍后刷新。',
        2 => '订单已取消。',
        4 => '订单已折抵。',
        _ => '请先刷新订单状态。',
      };
    }
  }

  Future<void> _resume() async {
    if (_busy) return;
    if (!_hasOrder) {
      final pending = _pending;
      if (pending == null || pending.planId != widget.plan.id) return;
      final period = _options
          .where((opt) => opt.period == checkoutPeriod(pending.period))
          .firstOrNull;
      if (period == null) return;
      _selection = period;
      _tradeNo = pending.tradeNo;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final chosen = _method?.id;
      final methods = await XBoardSDK.getPaymentMethods();
      _methods =
          methods.where((m) => m.isAvailable && m.id.isNotEmpty).toList();
      _method = _methods.where((v) => v.id == chosen).firstOrNull;
      await _readOrder();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelPending() async {
    final trade = _tradeNo ?? _pending?.tradeNo;
    if (_busy || trade == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消待支付订单？'),
        content: Text('订单号 $trade\n已发起付款时请先刷新状态，避免重复支付。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保留订单'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认取消'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final ok = await XBoardSDK.cancelOrder(trade);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _tradeNo = null;
        _pending = null;
        _order = null;
        _method = null;
      } else {
        _message = '无法取消，请刷新订单状态。';
      }
    });
  }

  Future<void> _pay() async {
    final trade = _tradeNo;
    final order = _order;
    final method = _method;
    if (_busy || trade == null || order == null || order.status != 0) return;
    final amount = orderYuan(order.totalAmount!);
    if (amount > 0 && method == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      // Always confirm price and order state again after any time on this page.
      await _readOrder();
      if (!mounted || _order?.status != 0) return;
      if (_order?.totalAmount != order.totalAmount) {
        _message = '订单金额已变更，请再次确认。';
        return;
      }
      final response = await XBoardSDK.payment.submitOrderPayment(
        PaymentRequest(tradeNo: trade, method: amount == 0 ? '0' : method!.id),
      );
      if (!mounted) return;
      final result = response.data;
      if (!response.success || result == null) throw const FormatException();
      final code = checkoutPayload(result);
      if (code == null) throw const FormatException();
      final network = CoinNetwork.method(method?.id);
      final gatewayId = CoinOrder.idFromLink(code);
      final bool? paid;
      if (code.isNotEmpty && (network != null || gatewayId != null)) {
        if (network == null ||
            gatewayId == null ||
            result['type'].toString() != '1') {
          throw const FormatException();
        }
        paid = await CoinCheckout.show(
          context,
          CoinOrder(network, trade, gatewayId, order.totalAmount!.toInt()),
        );
      } else {
        paid = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => PaymentGatewayPage(
              paymentUrl: code,
              tradeNo: trade,
              methodName: method?.name,
              amount: amount,
            ),
          ),
        );
      }
      if (!mounted) return;
      if (paid == true) {
        await _finish();
      } else {
        await _readOrder();
      }
    } catch (_) {
      _message = '未取得支付结果，请先刷新订单状态，不要重复付款。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    if (!mounted) return;
    var text = '支付成功，已请求刷新订阅';
    try {
      await ref
          .read(xboardUserProvider.notifier)
          .refreshSubscriptionInfoAfterPayment();
    } catch (_) {
      text = '支付成功，请稍后手动刷新订阅。';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Widget _choices(ThemeData theme) {
    final c = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('选择支付方式', style: theme.textTheme.titleMedium),
        if (_methods.isEmpty) const Text('暂无可用支付方式，请刷新重试。'),
        for (final m in _methods)
          Builder(
            builder: (_) {
              final network = CoinNetwork.method(m.id);
              final color = switch (network) {
                CoinNetwork.tron => const Color(0xff108669),
                CoinNetwork.base => const Color(0xff2464dc),
                null => const Color(0xff147cfa),
              };
              final selected = m.id == _method?.id;
              final detail = [
                if (network != null)
                  network == CoinNetwork.base
                      ? 'Base 主网 · 原生 USDC'
                      : 'TRON · TRC20',
                if (m.feePercent > 0) '手续费 ${m.feePercent}%',
              ].join(' · ');
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: selected ? c.primary : c.outlineVariant,
                      width: selected ? 1.5 : 1,
                    ),
                  ),
                  color: selected ? c.primaryContainer : c.surfaceContainerLow,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    enabled: !_busy,
                    selected: selected,
                    onTap: () => setState(() => _method = m),
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: color,
                      child: network == null
                          ? const Icon(
                              Icons.account_balance_wallet_rounded,
                              color: Colors.white,
                              size: 19,
                            )
                          : Text(
                              network == CoinNetwork.tron ? '₮' : r'$',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                fontSize: 20,
                              ),
                            ),
                    ),
                    title: Text(
                      network?.symbol ?? m.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: detail.isEmpty ? null : Text(detail),
                    trailing: Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked,
                      color: selected ? c.primary : c.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = cloudTheme(Theme.of(context));
    final pending = _pending;
    final canResume = pending != null &&
        pending.planId == widget.plan.id &&
        _options.any((opt) => opt.period == checkoutPeriod(pending.period));
    final amount = _order?.totalAmount;
    final canPay = _order?.status == 0 && amount != null;
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !_busy,
        child: Scaffold(
          appBar: AppBar(
            title: Text(_hasOrder ? '核对订单' : '购买套餐'),
            actions: [
              IconButton(
                icon: const Icon(Icons.headset_mic_outlined),
                tooltip: '联系客服',
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => OnlineSupportPage(
                              subject: '购买咨询',
                              orderNumber: _tradeNo,
                            ),
                          ),
                        ),
              ),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CloudHorizon(
                        title: widget.plan.name,
                        subtitle:
                            '${widget.plan.trafficText}  ·  ${formatSpeed(widget.plan.speedLimit)}',
                        icon: Icons.shopping_bag_outlined,
                      ),
                      const SizedBox(height: 20),
                      if (_busy) const LinearProgressIndicator(),
                      if (_message != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            _message!,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                        ),
                      if (!_hasOrder && pending != null) ...[
                        Text('已有待支付订单  ${pending.orderPlan?.name ?? ''}'),
                        SelectableText(pending.tradeNo!),
                        const SizedBox(height: 14),
                        if (canResume)
                          FilledButton(
                            onPressed: _busy ? null : _resume,
                            child: const Text('继续此订单'),
                          )
                        else
                          const Text('请在原套餐中完成支付，或确认取消原订单后再购买。'),
                        TextButton(
                          onPressed: _busy ? null : _cancelPending,
                          child: const Text('取消待支付订单'),
                        ),
                      ] else if (!_hasOrder) ...[
                        const Text(
                          '选择购买选项',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final option in _options)
                          Card(
                            margin: const EdgeInsets.only(bottom: 9),
                            color: option == _selection
                                ? theme.colorScheme.primaryContainer
                                : theme.colorScheme.surfaceContainerLow,
                            child: RadioListTile<PlanOption>(
                              value: option,
                              groupValue: _selection,
                              onChanged: _busy
                                  ? null
                                  : (value) => setState(() {
                                        _selection = value;
                                        _couponValid = false;
                                        _message = null;
                                      }),
                              title: Text(option.label),
                              secondary: Text(
                                _money(option.price),
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: _coupon,
                          enabled: !_busy,
                          onChanged: (_) => setState(() {
                            _couponValid = false;
                            _message = null;
                          }),
                          decoration: InputDecoration(
                            labelText: '优惠码（选填）',
                            border: const OutlineInputBorder(),
                            suffixIcon: TextButton(
                              onPressed: _busy || _coupon.text.trim().isEmpty
                                  ? null
                                  : _verifyCoupon,
                              child: Text(_couponValid ? '已验证' : '验证'),
                            ),
                          ),
                        ),
                        if (_balance != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text('账户余额  ${_money(_balance!)}'),
                          ),
                        const SizedBox(height: 16),
                        if (_methods.isNotEmpty) ...[
                          _choices(theme),
                          const SizedBox(height: 14),
                        ],
                        const Text('创建订单后可核对优惠和余额抵扣后的金额。'),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed:
                              _busy || _selection == null ? null : _create,
                          child: const Text('确认创建订单'),
                        ),
                      ] else ...[
                        Text('周期  ${_selection!.label}'),
                        SelectableText(
                          '订单号  $_tradeNo',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (canPay) ...[
                          const SizedBox(height: 16),
                          Text(
                            '订单应付  ${_money(orderYuan(amount))}',
                            style: theme.textTheme.titleLarge,
                          ),
                          if (amount > 0) ...[
                            const SizedBox(height: 12),
                            _choices(theme),
                          ],
                          const SizedBox(height: 14),
                          FilledButton(
                            onPressed: _busy || (amount > 0 && _method == null)
                                ? null
                                : _pay,
                            child: Text(amount == 0 ? '确认开通' : '确认并获取支付码'),
                          ),
                          TextButton(
                            onPressed: _busy ? null : _cancelPending,
                            child: const Text('取消该订单'),
                          ),
                        ],
                        OutlinedButton(
                          onPressed: _busy ? null : _resume,
                          child: const Text('刷新订单状态'),
                        ),
                      ],
                    ],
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

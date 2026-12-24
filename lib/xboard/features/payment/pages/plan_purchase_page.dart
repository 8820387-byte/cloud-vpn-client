import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/widgets/cloud_sheet.dart';
import '../models/checkout_api.dart';
import '../models/checkout_options.dart';
import '../models/plan_options.dart';
import 'payment_gateway_page.dart';
import '../widgets/plan_description_widget.dart';
import 'coin_checkout.dart';
import '../models/coin_invoice.dart';
import '../../online_support/online_support.dart';

class PlanPurchasePage extends ConsumerStatefulWidget {
  final PlanData plan;
  final PlanCategory? category;
  final CheckoutApi api;

  const PlanPurchasePage({
    super.key,
    required this.plan,
    this.category,
    this.api = const CheckoutApi(),
  });

  static Future<void> show(
    BuildContext context,
    PlanData plan,
    PlanCategory category,
  ) =>
      showCloudSheet<void>(
        context,
        (_) => PlanPurchasePage(plan: plan, category: category),
      );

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
  bool _couponOpen = false;
  CheckoutApi get _api => widget.api;
  bool get _hasOrder => _tradeNo != null;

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
        _api.balance().then((value) => _balance = value),
        _api.methods().then((methods) {
          _methods =
              methods.where((m) => m.isAvailable && m.id.isNotEmpty).toList();
          _method = _methods.firstOrNull;
        }),
        _api.orders().then((orders) {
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
    final valid = await _api.checkCoupon(code, widget.plan.id);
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
      final trade = await _api.create(
          widget.plan.id, selection.period, coupon.isEmpty ? null : coupon);
      if (!isTradeNo(trade)) {
        throw const FormatException();
      }
      _tradeNo = trade;
      await _readOrder();
    } catch (_) {
      // If the response was lost, look up the server's order before any retry.
      final orders = await _api.orders();
      _pending = orders
          .where((o) => o.status == 0 && isTradeNo(o.tradeNo))
          .firstOrNull;
      _message = '订单未确认，请先核对待支付订单。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One tap creates the order and opens the payment, but only while the server
  /// charges exactly the price on screen. Otherwise the customer sees the final
  /// amount and confirms it.
  Future<void> _checkout() async {
    final shown = _selection?.price;
    final method = _method;
    if (shown == null) return;
    await _create();
    if (!mounted || method == null || _order?.status != 0) return;
    if (sameAmount(_order?.totalAmount, shown)) await _pay();
  }

  Future<void> _readOrder() async {
    final trade = _tradeNo;
    if (trade == null) return;
    final order = await _api.order(trade);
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
      final methods = await _api.methods();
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
    final ok = await _api.cancel(trade);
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
      final result = await _api.pay(trade, amount == 0 ? '0' : method!.id);
      if (!mounted) return;
      if (result == null) throw const FormatException();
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
    if (_methods.isEmpty) {
      return Text(_busy ? '正在读取付款方式…' : '暂无可用付款方式，请刷新重试。',
          style: TextStyle(color: c.onSurfaceVariant));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('付款方式',
            style: TextStyle(
                color: c.onSurfaceVariant,
                fontSize: 14,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 9),
        LayoutBuilder(builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = ((box.maxWidth + 10) / (100 * scale + 10))
              .floor()
              .clamp(1, _methods.length < 3 ? _methods.length : 3);
          final width = (box.maxWidth + 10) / columns - 10;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (final m in _methods)
              SizedBox(width: width, child: _payTile(theme, m)),
          ]);
        }),
      ],
    );
  }

  Widget _payTile(ThemeData theme, PaymentMethodData m) {
    final c = theme.colorScheme;
    final network = CoinNetwork.method(m.id);
    final selected = m.id == _method?.id;
    final detail = [
      switch (network) {
        CoinNetwork.tron => 'TRC20 网络',
        CoinNetwork.base => 'Base 网络',
        null => m.name.contains('支付宝') ? '扫码支付' : '在线支付',
      },
      if (m.feePercent > 0) '手续费 ${m.feePercent}%',
    ].join('\n');
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? c.primaryContainer : c.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
              color: selected ? c.primary : c.outlineVariant,
              width: selected ? 1.8 : .8),
        ),
        child: InkWell(
          onTap: _busy ? null : () => setState(() => _method = m),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(network?.symbol ?? m.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(detail,
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(ThemeData theme, String price) {
    final c = theme.colorScheme;
    final option = _selection;
    return CloudSurface(
      padding: const EdgeInsets.fromLTRB(14, 14, 18, 14),
      child: Row(children: [
        TripArt(
            option == null
                ? null
                : planArt(option, widget.plan.transferEnable),
            size: 52),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.plan.name,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                  [
                    widget.plan.trafficText,
                    if (option != null) option.label,
                    formatSpeed(widget.plan.speedLimit),
                  ].join(' · '),
                  style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(price,
            style: const TextStyle(
                fontSize: 27, height: 1.2, fontWeight: FontWeight.w700)),
      ]),
    );
  }

  List<Widget> _pendingView(OrderData pending, bool canResume) => [
        CloudSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('你有一笔还没付款的订单  ${pending.orderPlan?.name ?? ''}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              SelectableText(pending.tradeNo!),
              if (!canResume)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('请在原套餐中完成付款，或取消原订单后再购买。'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (canResume)
          FilledButton(
            onPressed: _busy ? null : _resume,
            child: const Text('继续付款'),
          ),
        TextButton(
          onPressed: _busy ? null : _cancelPending,
          child: const Text('取消这笔订单'),
        ),
      ];

  List<Widget> _draftView(ThemeData theme) => [
        _summary(
            theme, _selection == null ? '—' : formatYuan(_selection!.price)),
        if (_options.length > 1) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final option in _options)
              ChoiceChip(
                label: Text('${option.label}  ${formatYuan(option.price)}'),
                selected: option == _selection,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                          _selection = option;
                          _couponValid = false;
                          _message = null;
                        }),
              ),
          ]),
        ],
        const SizedBox(height: 18),
        _choices(theme),
        const SizedBox(height: 8),
        if (!_couponOpen)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed:
                  _busy ? null : () => setState(() => _couponOpen = true),
              child: const Text('有优惠码？'),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: TextField(
              controller: _coupon,
              enabled: !_busy,
              onChanged: (_) => setState(() {
                _couponValid = false;
                _message = null;
              }),
              decoration: InputDecoration(
                labelText: '优惠码（选填）',
                suffixIcon: TextButton(
                  onPressed: _busy || _coupon.text.trim().isEmpty
                      ? null
                      : _verifyCoupon,
                  child: Text(_couponValid ? '已验证' : '验证'),
                ),
              ),
            ),
          ),
        if ((_balance ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 4),
            child: Text('账户余额 ${formatYuan(_balance!)}，下单时自动抵扣。'),
          ),
        const SizedBox(height: 6),
        FilledButton(
          onPressed: _busy || _selection == null ? null : _checkout,
          child: Text(_methods.isEmpty ? '创建订单' : '去付款'),
        ),
        if (widget.plan.content?.trim() case final String text
            when text.isNotEmpty)
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            shape: const Border(),
            collapsedShape: const Border(),
            title: const Text('套餐说明', style: TextStyle(fontSize: 14)),
            children: [PlanDescriptionWidget(content: text)],
          ),
      ];

  List<Widget> _orderView(ThemeData theme) {
    final amount = _order?.totalAmount;
    final canPay = _order?.status == 0 && amount != null;
    return [
      _summary(theme, canPay ? formatYuan(orderYuan(amount)) : '—'),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: SelectableText('订单号  $_tradeNo',
            style: theme.textTheme.bodySmall),
      ),
      if (canPay) ...[
        if (amount > 0) ...[const SizedBox(height: 14), _choices(theme)],
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _busy || (amount > 0 && _method == null) ? null : _pay,
          child: Text(
              amount == 0 ? '确认开通' : '付款 ${formatYuan(orderYuan(amount))}'),
        ),
      ],
      const SizedBox(height: 6),
      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
        TextButton(
          onPressed: _busy ? null : _resume,
          child: const Text('刷新订单状态'),
        ),
        if (canPay)
          TextButton(
            onPressed: _busy ? null : _cancelPending,
            child: const Text('取消订单'),
          ),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pending;
    final canResume = pending != null &&
        pending.planId == widget.plan.id &&
        _options.any((opt) => opt.period == checkoutPeriod(pending.period));
    return PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CloudSheetHeader(
              title: _hasOrder ? '核对订单' : '确认订单',
              canClose: !_busy,
              actions: [
                IconButton(
                  icon: const Icon(Icons.headset_mic_outlined, size: 22),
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
            SizedBox(
                height: 3,
                child: _busy ? const LinearProgressIndicator() : null),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_message!,
                          style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  if (_hasOrder)
                    ..._orderView(theme)
                  else if (pending != null)
                    ..._pendingView(pending, canResume)
                  else
                    ..._draftView(theme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

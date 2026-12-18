import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/providers/xboard_user_provider.dart';
import '../payment/widgets/alipay_checkout.dart';
import '../online_support/pages/online_support_page.dart';
import 's5_models.dart';
import 's5_guard_panel.dart';
import 's5_service.dart';

class S5Page extends StatefulWidget {
  const S5Page({super.key, this.embedded = false, this.showPlans = false});
  final bool embedded;
  final bool showPlans;
  @override
  State<S5Page> createState() => _S5PageState();
}

class _S5PageState extends State<S5Page> {
  final api = S5Service();
  final note = TextEditingController();
  late bool shop = widget.showPlans;
  late Future<List<S5Order>> items = api.orders();
  String region = regionPrices.keys.first;
  int months = 1, tier = 1;
  bool submitting = false;
  Map? checkout;
  String? error;

  @override
  void dispose() {
    api.dispose();
    note.dispose();
    super.dispose();
  }

  void refresh() => setState(() {
        items = api.orders();
        shop = false;
      });
  void support() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const OnlineSupportPage()));

  @override
  Widget build(BuildContext context) {
    final content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 790),
          child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 30),
              children: [
                Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChoiceChip(
                          label: const Text('我的独享'),
                          selected: !shop,
                          showCheckmark: false,
                          onSelected: submitting
                              ? null
                              : (_) => setState(() => shop = false)),
                      ChoiceChip(
                          label: const Text('选购套餐'),
                          selected: shop,
                          showCheckmark: false,
                          onSelected: submitting
                              ? null
                              : (_) => setState(() => shop = true)),
                      if (!shop)
                        IconButton(
                            tooltip: '刷新订单',
                            icon: const Icon(Icons.refresh),
                            onPressed: refresh),
                    ]),
                const SizedBox(height: 18),
                if (shop)
                  ..._catalog()
                else
                  FutureBuilder<List<S5Order>>(
                      future: items,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Padding(
                              padding: EdgeInsets.all(40),
                              child:
                                  Center(child: CircularProgressIndicator()));
                        }
                        if (snapshot.hasError) {
                          return _box([
                            Text(snapshot.error is S5Error
                                ? snapshot.error.toString()
                                : '暂时无法读取订单，请再次刷新。'),
                            TextButton(
                                onPressed: refresh, child: const Text('重新加载'))
                          ]);
                        }
                        final list = snapshot.data ?? [];
                        if (list.isEmpty) {
                          return _box([
                            _title('暂无独享代理'),
                            const Text('开通后可在这里查看住宅出口、到期时间和专属 SOCKS5 连接信息。'),
                            FilledButton.icon(
                                onPressed: () => setState(() => shop = true),
                                icon: const Icon(Icons.add),
                                label: const Text('选购 S5 独享代理')),
                          ]);
                        }
                        return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final item in list)
                                _OrderCard(
                                    key: ObjectKey(item),
                                    order: item,
                                    loadOrders: api.orders,
                                    refresh: refresh)
                            ]);
                      }),
                const SizedBox(height: 10),
                Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                        onPressed: support,
                        icon: const Icon(Icons.support_agent),
                        label: const Text('联系客服 · 咨询开通或续费'))),
              ]),
        ));
    final theme = cloudTheme(Theme.of(context));
    if (widget.embedded) return Theme(data: theme, child: content);
    return Theme(
        data: theme,
        child: Scaffold(
            appBar: AppBar(title: const Text('S5 独享代理')),
            body: SafeArea(child: content)));
  }

  Widget _title(String text) => Text(text,
      style: Theme.of(context)
          .textTheme
          .titleLarge
          ?.copyWith(fontWeight: FontWeight.bold));
  Widget _box(List<Widget> children) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final x in children)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6), child: x),
          ])));

  List<Widget> _catalog() {
    final basePrice = regionPrices[region]!;
    final price = basePrice * tier;
    final total = price * months;
    return [
      if (checkout != null) ...[
        _box([
          _title('已有待核对的订单'),
          const Text('请先查看支付结果，避免重复下单。'),
          FilledButton(onPressed: _showPayment, child: const Text('继续查看收银台'))
        ]),
        const SizedBox(height: 16),
      ],
      _box([
        const CloudHorizon(
            title: '独享住宅 IP',
            subtitle: '独立出口 · 不限流量',
            icon: Icons.fingerprint_rounded),
        const Text('在「我的独享」复制专属 S5 地址。大陆使用需搭配中转或流量套餐。'),
        const Text('地区（美国、日本随机分配城市）',
            style: TextStyle(fontWeight: FontWeight.w600)),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final key in regionPrices.keys)
            ChoiceChip(
                label: Text(key.split(' · ').first),
                showCheckmark: false,
                selected: region == key,
                onSelected:
                    submitting ? null : (_) => setState(() => region = key))
        ]),
        TextButton.icon(
            icon: const Icon(Icons.support_agent),
            label: const Text('其他地区，联系客服定制'),
            onPressed: submitting
                ? null
                : () => OnlineSupportPage.createTicket(
                      context,
                      subject: 'S5 独享代理地区定制',
                      messageHint: '请填写希望开通的地区、带宽和使用时长。',
                    )),
        const Text('带宽', style: TextStyle(fontWeight: FontWeight.w600)),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final t in s5Tiers.entries)
            ChoiceChip(
                label: Text('${t.value} · ¥${basePrice * t.key}/月'),
                showCheckmark: false,
                selected: tier == t.key,
                onSelected:
                    submitting ? null : (_) => setState(() => tier = t.key))
        ]),
        const Text('时长'),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final n in s5Durations)
            ChoiceChip(
                label: Text('$n 个月'),
                selected: months == n,
                onSelected:
                    submitting ? null : (_) => setState(() => months = n))
        ]),
        TextField(
            controller: note,
            maxLength: 160,
            maxLines: 2,
            enabled: !submitting,
            decoration: const InputDecoration(
                labelText: '备注（选填）',
                hintText: '请勿填写密码或订阅链接',
                border: OutlineInputBorder())),
        const Divider(),
        Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _title('预计 ¥$total'),
              Text('¥$price / 月 × $months 个月'),
            ]),
        const Text('以收银台实际金额为准。付款后等待服务分配。'),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
                onPressed: submitting || checkout != null
                    ? null
                    : () => _confirm(total),
                icon: const Icon(Icons.shopping_cart_outlined),
                label: Text(submitting ? '正在创建订单…' : '立即购买'))),
      ]),
    ];
  }

  Future<void> _confirm(int total) async {
    if (submitting || checkout != null) return;
    final consent = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('确认独享订单'),
              content: Text(
                  '$region · ${s5Tiers[tier]} · $months 个月\n预计 ¥$total。确认后将创建订单，需自行扫码付款。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('返回修改')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('确认下单')),
              ],
            ));
    if (consent != true || !mounted || submitting) return;
    setState(() {
      submitting = true;
      error = null;
    });
    try {
      final response = await api.create(
          region: region, months: months, tier: tier, note: note.text);
      if (!mounted) return;
      setState(() => checkout = response);
      await _showPayment(autoOpen: true);
    } catch (e) {
      if (mounted) {
        setState(() => error = e is S5Error ? e.message : '服务暂不可用，请先核对订单状态。');
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  Future<void> _showPayment({bool autoOpen = false}) async {
    final order = checkout;
    if (order == null) return;
    final result = await showDialog<String>(
        context: context,
        builder: (_) =>
            _PaymentDialog(api: api, order: order, autoOpen: autoOpen));
    if (!mounted || result == null) return;
    setState(() => checkout = null);
    if (result == 'paid') {
      refresh();
      unawaited(ProviderScope.containerOf(context, listen: false)
          .read(xboardUserProvider.notifier)
          .refreshSubscriptionInfoAfterPayment());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('支付已确认，已请求刷新订阅。')));
    }
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog(
      {required this.api, required this.order, required this.autoOpen});
  final bool autoOpen;
  final S5Service api;
  final Map order;
  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog>
    with WidgetsBindingObserver {
  bool recheck = false;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (busy) {
      recheck = true;
    } else {
      check();
    }
  }

  Timer? timer;
  bool busy = false;
  String hint = '等待支付，付款后将自动更新状态';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 4), (t) {
      if (t.tick > 150) {
        t.cancel();
        return;
      }
      check();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  Future<void> check() async {
    if (busy) return;
    busy = true;
    try {
      final state = await widget.api.status(widget.order);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (paymentComplete(state)) {
        timer?.cancel();
        Navigator.pop(context, 'paid');
      } else if (['expired', 'cancelled', 'canceled', 'failed']
          .contains(state)) {
        timer?.cancel();
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('订单已失效或取消，未确认付款。')));
        Navigator.pop(context, 'closed');
      } else {
        setState(() => hint = '暂未确认付款，请勿重复支付。');
      }
    } catch (_) {
      if (mounted) setState(() => hint = '暂未查到支付结果，请稍后重试。');
    } finally {
      busy = false;
      if (recheck && mounted && ModalRoute.of(context)?.isCurrent == true) {
        recheck = false;
        check();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return AlertDialog(
      title: const Text('独享代理收银台'),
      content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(order['plan_name']?.toString() ?? '独享住宅 IP'),
        const SizedBox(height: 12),
        Text('应付 ¥${order['exact_amount'] ?? order['amount']}',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        AlipayCheckout(
            key: ValueKey((order['qr_text'], order['pay_url'])),
            autoOpen: widget.autoOpen,
            qrText: order['qr_text']?.toString(),
            qrImage: order['qr_img']?.toString(),
            payUrl: order['pay_url']?.toString()),
        Text(hint),
      ])),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        FilledButton(onPressed: check, child: const Text('查询支付结果'))
      ],
    );
  }
}

class _OrderCard extends StatefulWidget {
  const _OrderCard(
      {super.key,
      required this.order,
      required this.loadOrders,
      required this.refresh});
  final S5Order order;
  final Future<List<S5Order>> Function() loadOrders;
  final VoidCallback refresh;
  @override
  State<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends State<_OrderCard> {
  Timer? ticker;
  @override
  void initState() {
    super.initState();
    final expiry = widget.order.expires;
    if (expiry != null && expiry.isAfter(DateTime.now())) {
      ticker = Timer(
          expiry.difference(DateTime.now()) + const Duration(seconds: 1), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  Future<void> _copy(bool uri) async {
    final value = widget.order.connection(uri: uri);
    if (value == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已复制，内容可能含有密码，请勿转发。')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('复制失败，请重试。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text([
                o.expired ? '已到期' : o.state,
                if (o.bandwidth.isNotEmpty) o.bandwidth,
                if (o.expires != null)
                  '到期 ${o.expires.toString().split(' ').first}'
              ].join('  ·  ')),
              if (o.active) ...[
                const Divider(height: 28),
                if (o.exitIp.isNotEmpty) Text('住宅出口  ${o.exitIp}'),
                if (o.guard != null)
                  S5GuardPanel(
                      order: o,
                      loadOrders: widget.loadOrders,
                      refresh: widget.refresh),
                if (o.canCopy) ...[
                  Text('SOCKS5  ${o.address}'),
                  const SizedBox(height: 8),
                  Wrap(spacing: 10, runSpacing: 6, children: [
                    OutlinedButton(
                        onPressed: () => _copy(false),
                        child: const Text('复制连接信息')),
                    FilledButton(
                        onPressed: () => _copy(true),
                        child: const Text('复制 socks5://')),
                  ]),
                ] else
                  const Text('当前线路通过订阅连接，未单独分配 S5 直连凭据。'),
              ] else if (o.state == '待开通')
                const Text('正在分配线路，开通后请刷新订阅。'),
            ])));
  }
}

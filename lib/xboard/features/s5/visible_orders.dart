import 'dart:async';

import 'package:flutter/widgets.dart';

import 's5_models.dart';

/// Both surfaces use the same deadline, even if the page stays open.
class VisibleOrders extends StatefulWidget {
  const VisibleOrders({super.key, required this.orders, required this.builder});

  final List<S5Order> orders;
  final Widget Function(BuildContext, List<S5Order>) builder;

  @override
  State<VisibleOrders> createState() => _VisibleOrdersState();
}

class _VisibleOrdersState extends State<VisibleOrders>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _timer?.cancel();
    final visible = widget.orders.where((o) => !o.expired).toList();
    final deadlines = visible.map((o) => o.expires).whereType<DateTime>();
    if (deadlines.isNotEmpty) {
      final next = deadlines.reduce((a, b) => a.isBefore(b) ? a : b);
      final raw = next.difference(DateTime.now());
      // 限制单次 Timer 间隔在 1 秒～1 小时，防止临界负间隔触发死循环重绘或年付超长定时器
      final wait = raw <= const Duration(seconds: 1)
          ? const Duration(seconds: 1)
          : raw > const Duration(hours: 1)
              ? const Duration(hours: 1)
              : raw;
      _timer = Timer(wait, () {
        if (mounted) setState(() {});
      });
    }
    return widget.builder(context, visible);
  }
}

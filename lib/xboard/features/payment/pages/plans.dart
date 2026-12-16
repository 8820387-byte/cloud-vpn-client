import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'package:fl_clash/xboard/features/auth/providers/xboard_user_provider.dart';
import 'package:fl_clash/xboard/features/subscription/providers/xboard_subscription_provider.dart';
import 'package:fl_clash/xboard/features/s5/s5_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/checkout_options.dart';
import '../models/plan_options.dart';
import '../widgets/plan_description_widget.dart';
import 'plan_purchase_page.dart';

class PlansView extends ConsumerStatefulWidget {
  const PlansView({super.key});
  @override
  ConsumerState<PlansView> createState() => _PlansViewState();
}

class _PlansViewState extends ConsumerState<PlansView> {
  PlanCategory _category = PlanCategory.period;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(xboardSubscriptionProvider.notifier);
      if (ref.read(xboardSubscriptionProvider).isEmpty) {
        controller.refreshPlans();
      } else {
        controller.autoRefreshIfNeeded();
      }
    });
  }

  Future<void> _refreshPlans() =>
      ref.read(xboardSubscriptionProvider.notifier).refreshPlans();

  void _select(PlanCategory category) {
    if (category == PlanCategory.dedicated) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const S5Page(showPlans: true)),
      );
    } else {
      setState(() => _category = category);
    }
  }

  Widget _card(PlanData plan, PlanOption first) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final description = plan.content?.trim();
    return Card(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(plan.name,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text('¥${first.price.toStringAsFixed(2)}',
                      style: theme.textTheme.headlineSmall?.copyWith(
                          color: colors.primary, fontWeight: FontWeight.bold)),
                  Text(first.label,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: colors.onSurfaceVariant)),
                ]),
            const SizedBox(height: 8),
            Wrap(spacing: 18, runSpacing: 6, children: [
              _detail(Icons.data_usage, plan.trafficText),
              _detail(Icons.speed, formatSpeed(plan.speedLimit)),
            ]),
            if (description != null && description.isNotEmpty) ...[
              const Divider(height: 26),
              PlanDescriptionWidget(content: description),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) =>
                        PlanPurchasePage(plan: plan, category: _category)),
              ),
              icon: const Icon(Icons.shopping_cart_outlined, size: 18),
              label: const Text('立即购买'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(IconData icon, String text) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 5),
      Text(text, style: TextStyle(color: color)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(xboardSubscriptionProvider);
    final state = ref.watch(userUIStateProvider);
    final choices = <(PlanData, PlanOption)>[];
    for (final plan in plans) {
      final options = plan.options.where((item) => item.category == _category);
      if (options.isNotEmpty) {
        choices
            .add((plan, options.reduce((a, b) => a.price <= b.price ? a : b)));
      }
    }
    choices.sort((a, b) => a.$2.price.compareTo(b.$2.price));
    return Scaffold(
      appBar: MediaQuery.sizeOf(context).width > 768 &&
              !Navigator.of(context).canPop()
          ? null
          : AppBar(title: const Text('套餐')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshPlans,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final category in PlanCategory.values)
                      ChoiceChip(
                        showCheckmark: false,
                        selected: _category == category,
                        label: Text(switch (category) {
                          PlanCategory.period => '周期套餐',
                          PlanCategory.traffic => '不限时间流量包',
                          PlanCategory.dedicated => 'S5 独享代理',
                        }),
                        onSelected: (_) => _select(category),
                      ),
                    IconButton(
                        tooltip: '刷新套餐',
                        onPressed: state.isLoading ? null : _refreshPlans,
                        icon: const Icon(Icons.refresh)),
                  ]),
              const SizedBox(height: 12),
              if (state.isLoading) const LinearProgressIndicator(),
              if (choices.isEmpty && !state.isLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 50),
                  child: Column(children: [
                    Text(plans.isEmpty && state.errorMessage != null
                        ? '无法加载套餐'
                        : '该分类暂时没有可售套餐'),
                    TextButton(
                        onPressed: _refreshPlans, child: const Text('重新加载')),
                  ]),
                )
              else
                LayoutBuilder(builder: (context, constraints) {
                  final columns =
                      ((constraints.maxWidth + 16) / 340).floor().clamp(1, 4);
                  final width = (constraints.maxWidth + 16) / columns - 16;
                  return Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      for (final (plan, option) in choices)
                        SizedBox(width: width, child: _card(plan, option)),
                    ],
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}

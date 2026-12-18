import 'package:fl_clash/xboard/features/shared/widgets/cloud_design.dart';
import 'package:fl_clash/common/mixin.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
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

class _PlansViewState extends ConsumerState<PlansView> with PageMixin {
  PlanCategory _category = PlanCategory.period;

  @override
  void initState() {
    super.initState();
    ref.listenManual(isCurrentPageProvider(PageLabel.plans), (_, current) {
      if (current) initPageState();
    }, fireImmediately: true);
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

  double? _unit(PlanData plan, PlanOption option) {
    final count = switch (option.period) {
      'month_price' => 1,
      'quarter_price' => 3,
      'half_year_price' => 6,
      'year_price' => 12,
      'two_year_price' => 24,
      'three_year_price' => 36,
      _ => option.category == PlanCategory.traffic ? plan.transferEnable : 0,
    };
    return count > 0 ? option.price / count : null;
  }

  Widget _card(PlanData plan, PlanOption first, bool recommended) {
    final perUnit = _unit(plan, first);
    final description = plan.content?.trim();
    return CloudPlanTile(
        name: plan.name,
        price: '¥${first.price.toStringAsFixed(2)}',
        period: first.label,
        traffic: plan.trafficText,
        speed: formatSpeed(plan.speedLimit),
        unit: perUnit == null || first.period == 'month_price'
            ? null
            : '折合 ¥${perUnit.toStringAsFixed(perUnit < .1 ? 3 : 2)} / ${first.category == PlanCategory.traffic ? "GB" : "月"}',
        recommended: recommended,
        description: description == null || description.isEmpty
            ? null
            : PlanDescriptionWidget(content: description),
        onOpen: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                PlanPurchasePage(plan: plan, category: first.category))));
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
    final ranked = choices.where((c) => _unit(c.$1, c.$2) != null).toList()
      ..sort((a, b) => _unit(a.$1, a.$2)!.compareTo(_unit(b.$1, b.$2)!));
    final best = ranked.firstOrNull?.$1;
    final embedded = !Navigator.of(context).canPop();
    return Theme(
        data: cloudTheme(Theme.of(context)),
        child: Scaffold(
          appBar: embedded ? null : AppBar(title: const Text('商店')),
          body: SafeArea(
              child: Column(children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 740),
                    child: CloudSegments(
                        labels: const ['周期套餐', '流量包', '独享 IP'],
                        active: [
                          PlanCategory.period,
                          PlanCategory.traffic,
                          PlanCategory.dedicated
                        ].indexOf(_category),
                        onChange: (i) => setState(() => _category = [
                              PlanCategory.period,
                              PlanCategory.traffic,
                              PlanCategory.dedicated
                            ][i])))),
            Expanded(
                child: IndexedStack(
                    index: _category == PlanCategory.dedicated ? 1 : 0,
                    children: [
                  AnimatedSwitcher(
                      duration: const Duration(milliseconds: 230),
                      child: RefreshIndicator(
                          key: ValueKey(_category),
                          onRefresh: _refreshPlans,
                          child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(16),
                              children: [
                                Row(children: [
                                  Expanded(
                                      child: Text(
                                          _category == PlanCategory.period
                                              ? '选择周期套餐'
                                              : '选择流量包',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                  fontWeight:
                                                      FontWeight.w600))),
                                  IconButton(
                                      tooltip: '刷新套餐',
                                      onPressed: state.isLoading
                                          ? null
                                          : _refreshPlans,
                                      icon: const Icon(Icons.refresh_rounded,
                                          size: 21))
                                ]),
                                const SizedBox(height: 8),
                                if (state.isLoading)
                                  const LinearProgressIndicator(),
                                if (choices.isEmpty && !state.isLoading)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 50),
                                    child: Column(children: [
                                      Text(plans.isEmpty &&
                                              state.errorMessage != null
                                          ? '无法加载套餐'
                                          : '该分类暂时没有可售套餐'),
                                      TextButton(
                                          onPressed: _refreshPlans,
                                          child: const Text('重新加载')),
                                    ]),
                                  )
                                else
                                  LayoutBuilder(
                                      builder: (context, constraints) {
                                    final columns =
                                        ((constraints.maxWidth + 16) / 340)
                                            .floor()
                                            .clamp(1, 4);
                                    final width =
                                        (constraints.maxWidth + 16) / columns -
                                            16;
                                    return Wrap(
                                      spacing: 16,
                                      runSpacing: 16,
                                      children: [
                                        for (final (plan, option) in choices)
                                          SizedBox(
                                              width: width,
                                              child: _card(
                                                  plan, option, plan == best)),
                                      ],
                                    );
                                  }),
                              ]))),
                  const S5Page(embedded: true, showPlans: true),
                ])),
          ])),
        ));
  }
}

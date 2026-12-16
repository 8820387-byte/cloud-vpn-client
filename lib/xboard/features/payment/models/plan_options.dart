import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'checkout_options.dart';

extension CloudPlanOptions on PlanData {
  List<PlanOption> get options => planOptions(name, {
        'month_price': monthPrice,
        'quarter_price': quarterPrice,
        'half_year_price': halfYearPrice,
        'year_price': yearPrice,
        'two_year_price': twoYearPrice,
        'three_year_price': threeYearPrice,
        'onetime_price': onetimePrice,
      });

  String get trafficText => transferEnable >= 1024
      ? '${(transferEnable / 1024).toStringAsFixed(1)} TB'
      : '${transferEnable.toStringAsFixed(0)} GB';
}

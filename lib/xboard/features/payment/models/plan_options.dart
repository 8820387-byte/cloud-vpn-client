import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';
import 'checkout_options.dart';

/// Picture for a plan card; only decoration.
String planArt(PlanOption option, double gigabytes) => switch (option.period) {
      'month_price' => 'balloon',
      'quarter_price' => 'jet',
      'half_year_price' => 'bus',
      'year_price' => 'rocket',
      'two_year_price' || 'three_year_price' => 'ship',
      _ => option.category == PlanCategory.period
          ? 'plane'
          : gigabytes >= 500
              ? 'ship'
              : gigabytes >= 200
                  ? 'case'
                  : 'bag',
    };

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

  // The website sells the yearly plan as 2400 GB, so only huge sizes use TB.
  String get trafficText => transferEnable >= 10240
      ? '${(transferEnable / 1024).toStringAsFixed(1)} TB'
      : '${transferEnable.toStringAsFixed(0)} GB';
}

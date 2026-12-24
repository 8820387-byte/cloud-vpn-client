// Keep the XBoard period field distinct from the label shown at checkout.
// In particular, Cloud's 7-day trial uses onetime_price.
enum PlanCategory { period, traffic, dedicated }

class PlanOption {
  final String period;
  final double price;
  final String label;
  final PlanCategory category;
  const PlanOption(this.period, this.price, this.label, this.category);
}

List<PlanOption> planOptions(String name, Map<String, double?> prices) {
  const labels = {
    'month_price': '1 个月',
    'quarter_price': '3 个月',
    'half_year_price': '6 个月',
    'year_price': '1 年',
    'two_year_price': '2 年',
    'three_year_price': '3 年',
    'onetime_price': '不限时间',
  };
  final result = <PlanOption>[];
  for (final entry in labels.entries) {
    final price = prices[entry.key];
    if (price == null || !price.isFinite || price <= 0) continue;
    final oneTime = entry.key == 'onetime_price';
    final trial = oneTime && name.contains('体验卡');
    result.add(PlanOption(entry.key, price, trial ? '7 天体验' : entry.value,
        oneTime && !trial ? PlanCategory.traffic : PlanCategory.period));
  }
  return result;
}

/// 20 -> ¥20, 18.33 -> ¥18.33.
String formatYuan(double value) {
  final text = value.toStringAsFixed(2);
  return '¥${text.endsWith('.00') ? text.substring(0, text.length - 3) : text}';
}

/// Whether the order the server created costs exactly what the sheet showed.
/// Anything else (coupon, balance) must be shown to the customer first.
bool sameAmount(double? orderCents, double shownYuan) =>
    orderCents != null &&
    orderCents.isFinite &&
    orderCents.round() == (shownYuan * 100).round();

String formatSpeed(int? speed) =>
    speed == null || speed <= 0 ? '不限速' : '$speed Mbps';

bool isFinalOrder(int? status) => status == 2 || status == 3 || status == 4;

// The panel may store the newer cycle names after accepting legacy price keys.
String? checkoutPeriod(String? period) => switch (period) {
      'monthly' => 'month_price',
      'quarterly' => 'quarter_price',
      'half_yearly' => 'half_year_price',
      'yearly' => 'year_price',
      'two_yearly' => 'two_year_price',
      'three_yearly' => 'three_year_price',
      'onetime' => 'onetime_price',
      _ => period,
    };

// SDK Plan prices are already in yuan. Only Order.totalAmount is raw cents.
double orderYuan(double cents) => cents / 100;

bool isTradeNo(String? value) =>
    value != null && RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(value);

// An empty payload means balance settlement and requires a server recheck.
String? checkoutPayload(Map<String, dynamic> response) {
  final type = int.tryParse(response['type'].toString());
  final data = response['data'];
  if (type == -1 && data == true) return '';
  if (data is! String || (type != 0 && type != 1)) return null;
  final value = data.trim();
  if (type == 1) {
    final native = Uri.tryParse(value);
    if (native != null &&
        {'alipays', 'alipay'}.contains(native.scheme) &&
        alipayTarget(value) != null) {
      return value;
    }
    return secureLink(value);
  }
  return validQrPayload(value) ? value : null;
}

bool isCloudGateway(String link) {
  final safe = secureLink(link);
  return safe != null &&
      Uri.parse(safe).authority.toLowerCase() == 'pay.ihezu.me';
}

String? secureLink(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      text.contains(RegExp(r'[\s\\]'))) {
    return null;
  }
  return text;
}

bool validQrPayload(String value) {
  if (value.isEmpty || value.length > 2200) return false;
  final uri = Uri.tryParse(value);
  return uri != null &&
      (secureLink(value) != null ||
          {'weixin', 'alipay', 'alipays', 'wxp'}.contains(uri.scheme));
}

Uri? alipayTarget(String? raw, {String? method, bool resolved = false}) {
  final text = raw?.trim() ?? '';
  if (!validQrPayload(text)) return null;
  final uri = Uri.parse(text);
  final name = method?.toLowerCase() ?? '';
  if (name.contains('微信') ||
      name.contains('wechat') ||
      name.contains('wxpay') ||
      {'wxp', 'weixin'}.contains(uri.scheme)) {
    return null;
  }
  // Neither a payment method label nor a resolved payload authenticates a URL.
  if (!uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      text.contains(RegExp(r'[\s\\]'))) {
    return null;
  }
  if (uri.scheme == 'alipays') return uri;
  if (uri.scheme != 'alipay' &&
      !(uri.scheme == 'https' &&
          (uri.host == 'alipay.com' || uri.host.endsWith('.alipay.com')))) {
    return null;
  }
  return Uri.parse(
      'alipays://platformapi/startapp?saId=10000007&qrcode=${Uri.encodeComponent(text)}');
}

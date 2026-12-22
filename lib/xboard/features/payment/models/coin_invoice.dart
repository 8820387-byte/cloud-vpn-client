import '../../shared/customer_api.dart';

enum CoinNetwork {
  tron(2, 'usdt.trc20', 'USDT', 'TRON (TRC20)'),
  base(3, 'usdc.base', 'USDC', 'Base 主网');

  final int id;
  final String protocol, symbol, name;
  const CoinNetwork(this.id, this.protocol, this.symbol, this.name);

  static CoinNetwork? method(String? id) =>
      CoinNetwork.values.where((c) => c.id.toString() == id).firstOrNull;
  String get title => this == base ? 'Base 主网原生 USDC' : 'TRON (TRC20) 的 USDT';
  bool validAddress(String value) => (this == tron
          ? RegExp(r'^T[1-9A-HJ-NP-Za-km-z]{33}$')
          : RegExp(r'^0x(?!0{40}$)[0-9a-fA-F]{40}$'))
      .hasMatch(value);
}

enum InvoiceState {
  loading,
  waiting,
  confirming,
  paid,
  expired,
  canceled,
  invalid,
  offline,
  signedOut,
}

class Invoice {
  final InvoiceState state;
  final String address, amount;
  final int expiry, remaining, cents;
  const Invoice(
    this.state, {
    this.address = '',
    this.amount = '',
    this.expiry = 0,
    this.remaining = 0,
    this.cents = 0,
  });
  bool sameAs(Invoice previous) =>
      address == previous.address &&
      amount == previous.amount &&
      expiry == previous.expiry &&
      cents == previous.cents;
}

class CoinOrder {
  final CoinNetwork network;
  final String number, gatewayId;
  final int cents;
  const CoinOrder(this.network, this.number, this.gatewayId, this.cents);

  static String? idFromLink(String link) => RegExp(
        r'^https://cloud\.ihezu\.me/pay/checkout/([A-Za-z0-9]{18})$',
      ).firstMatch(link)?.group(1);

  Invoice verify(
    Map<String, dynamic> order,
    Map<String, dynamic>? info,
    int now,
  ) {
    const invalid = Invoice(InvoiceState.invalid);
    final payment = order['payment'];
    if (order['trade_no'] != number ||
        order['payment_id'].toString() != '${network.id}' ||
        payment is! Map ||
        payment['id'].toString() != '${network.id}' ||
        payment['payment'] != 'BEpusdt' ||
        cents <= 0 ||
        int.tryParse('${order['total_amount']}') != cents) {
      return invalid;
    }
    switch (order['status']) {
      case 3:
        return const Invoice(InvoiceState.paid);
      case 1:
        return const Invoice(InvoiceState.confirming);
      case 2:
      case 4:
        return const Invoice(InvoiceState.canceled);
      case 0:
        break;
      default:
        return invalid;
    }
    final fee = int.tryParse('${order['handling_amount'] ?? 0}');
    if (fee == null ||
        fee < 0 ||
        info == null ||
        info['trade_id'] != gatewayId ||
        info['trade_type'] != network.protocol ||
        info['order_id'] != '${network.id}-$number' ||
        info['fiat'] != 'CNY' ||
        info['reselect'] != false) {
      return invalid;
    }
    final price = RegExp(
      r'^(\d{1,10})(?:\.(\d{1,2})0*)?$',
    ).firstMatch('${info['money']}');
    if (price == null ||
        int.parse(price[1]!) * 100 +
                int.parse((price[2] ?? '').padRight(2, '0')) !=
            cents + fee) {
      return invalid;
    }
    switch (info['status']) {
      case 2:
      case 5:
        return const Invoice(InvoiceState.confirming);
      case 3:
        return const Invoice(InvoiceState.expired);
      case 4:
        return const Invoice(InvoiceState.canceled);
      case 1:
        break;
      default:
        return invalid;
    }
    final amount = info['actual_amount'],
        address = info['token'],
        created = info['created_at'],
        expires = info['expired_at'];
    if (amount is! String ||
        !RegExp(r'^\d{1,12}(?:\.\d{1,6})?$').hasMatch(amount) ||
        !amount.contains(RegExp('[1-9]')) ||
        address is! String ||
        !network.validAddress(address) ||
        created is! int ||
        expires is! int ||
        // 允许最多 60 秒边缘时钟偏移，避免 Cloudflare HTTP Date 整秒偏差误判为 invalid 终态
        created > now + 60 ||
        created >= expires) {
      return invalid;
    }
    if (expires <= now) return const Invoice(InvoiceState.expired);
    return Invoice(
      InvoiceState.waiting,
      address: address,
      amount: amount,
      expiry: expires,
      remaining: expires - now,
      cents: cents + fee,
    );
  }

  Future<Invoice> load(CustomerApi api) async {
    final started = Stopwatch()..start();
    final detail = await api.request(
      '/api/v1/user/order/detail?trade_no=$number',
    );
    final order = detail['data'] as Map<String, dynamic>;
    if (order['status'] != 0 ||
        order['payment_id'].toString() != '${network.id}' ||
        order['trade_no'] != number) {
      return verify(order, null, 0);
    }
    final (info, time) = await api.gateway(gatewayId);
    return verify(
      order,
      info,
      (time.millisecondsSinceEpoch + started.elapsedMilliseconds + 999) ~/ 1000,
    );
  }
}

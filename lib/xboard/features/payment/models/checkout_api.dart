import 'package:fl_clash/xboard/sdk/xboard_sdk.dart';

/// Server calls used by the order sheet, kept in one place so the payment flow
/// can be tested without a network.
class CheckoutApi {
  const CheckoutApi();

  Future<double?> balance() async =>
      (await XBoardSDK.getUserInfo())?.balanceInYuan;

  Future<List<PaymentMethodData>> methods() => XBoardSDK.getPaymentMethods();

  Future<List<OrderData>> orders() => XBoardSDK.getOrders();

  Future<OrderData?> order(String trade) => XBoardSDK.getOrderByTradeNo(trade);

  Future<bool> checkCoupon(String code, int planId) =>
      XBoardSDK.checkCoupon(code: code, planId: planId);

  Future<bool> cancel(String trade) => XBoardSDK.cancelOrder(trade);

  /// Null when the server did not confirm the new order.
  Future<String?> create(int planId, String period, String? coupon) async {
    final r = await XBoardSDK.order
        .createOrder(planId: planId, period: period, couponCode: coupon);
    return r.success ? r.data : null;
  }

  /// Null when the server did not return a payment.
  Future<Map<String, dynamic>?> pay(String trade, String method) async {
    final r = await XBoardSDK.payment
        .submitOrderPayment(PaymentRequest(tradeNo: trade, method: method));
    return r.success ? r.data : null;
  }
}

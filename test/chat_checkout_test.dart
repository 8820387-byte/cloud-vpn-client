import 'dart:typed_data';
import 'package:fl_clash/xboard/features/online_support/online_support.dart';
import 'package:fl_clash/xboard/features/online_support/services/conversation.dart';
import 'package:fl_clash/xboard/features/online_support/services/ticket_service.dart';
import 'package:fl_clash/xboard/features/payment/models/coin_invoice.dart';
import 'package:fl_clash/xboard/features/payment/pages/coin_checkout.dart';
import 'package:fl_clash/xboard/features/shared/customer_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

class DemoDesk extends Conversation {
  DemoDesk() : super(CustomerApi());
  List<Map<String, dynamic>> messages = [];
  int posts = 0;
  bool closed = false, fail = false;
  String? request;
  SupportTicket get room => SupportTicket.parse({
        'id': 22,
        'subject': '购买咨询',
        'status': closed ? 1 : 0,
        'message': messages,
        'created_at': 1700000000,
        'user_id': 2
      });
  @override
  Future<List<SupportTicket>> list() async => messages.isEmpty ? [] : [room];
  @override
  Future<SupportTicket> detail(int id) async => room;
  @override
  Future<void> send(SupportTicket? active, String text, String subject,
      List<Uint8List> images, String request) async {
    posts++;
    this.request = request;
    if (fail) throw const FormatException();
    if (closed) {
      expect(active, isNull);
      closed = false;
      messages.clear();
    }
    messages.add({
      'id': messages.length + 1,
      'is_me': true,
      'message': text,
      'created_at': 1700000010
    });
  }
}

void main() {
  for (final network in CoinNetwork.values) {
    final order = CoinOrder(network, 'abc', 'OrderDemo012345678', 2800);
    final details = {
      'status': 0,
      'trade_no': 'abc',
      'total_amount': 2800,
      'handling_amount': 25,
      'payment_id': network.id,
      'payment': {'payment': 'BEpusdt', 'id': network.id}
    };
    final info = {
      'status': 1,
      'trade_id': order.gatewayId,
      'order_id': '${network.id}-abc',
      'trade_type': network.protocol,
      'token': network == CoinNetwork.tron ? 'T${'B' * 33}' : '0x${'ab' * 20}',
      'reselect': false,
      'money': '28.25',
      'fiat': 'CNY',
      'actual_amount': '3.972041',
      'created_at': 1000,
      'expired_at': 2200
    };
    test('${network.symbol}: exact canonical link and binding', () {
      expect(
          CoinOrder.idFromLink(
              'https://cloud.ihezu.me/pay/checkout/${order.gatewayId}'),
          order.gatewayId);
      for (final u in [
        'https://example.invalid',
        'http://cloud.ihezu.me',
        'https://cloud.ihezu.me.invalid'
      ]) {
        expect(
            CoinOrder.idFromLink('$u/pay/checkout/${order.gatewayId}'), isNull);
      }
      final invoice = order.verify(details, info, 1000);
      expect(invoice.address, info['token']);
      expect(invoice.cents, 2825);
      expect(invoice.amount, '3.972041');
      expect(invoice.remaining, 1200);
      // 允许 60 秒以内的边缘节点时钟偏移（30 秒偏移不应误判 invalid）
      expect(order.verify(details, info, 970).state, InvoiceState.waiting);
      for (final item in [
        {'trade_type': 'usdc.erc20'},
        {'money': '28.26'},
        {'trade_id': 'random'},
        {'fiat': 'USD'},
        {'actual_amount': '1.0000001'},
        {'actual_amount': '0.0'},
        {'token': 'invalid'},
        {'order_id': '1-abc'},
        {'reselect': true},
        {'status': 6},
        {'created_at': 4000}
      ]) {
        expect(order.verify(details, {...info, ...item}, 1200).state,
            InvoiceState.invalid);
      }
      expect(
          order.verify(
              {...details, 'status': 3, 'payment_id': 1}, info, 1200).state,
          InvoiceState.invalid);
      expect(order.verify(details, info, 2200).state, InvoiceState.expired);
      expect(order.verify(details, {...info, 'status': 2}, 1200).state,
          InvoiceState.confirming);
      expect(order.verify({...details, 'status': 2}, null, 0).state,
          InvoiceState.canceled);
      expect(order.verify({...details, 'status': 3}, null, 0).state,
          InvoiceState.paid);
    });
    testWidgets(
        '${network.symbol}: address only, no redirect, remove code when confirmed',
        (tester) async {
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var current = order.verify(details, info, 1200);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: CoinCheckout(order: order, query: () async => current))));
      await tester.pumpAndSettle();
      expect(find.text('3.972041'), findsOneWidget);
      expect(find.text('复制地址'), findsOneWidget);
      expect(find.text('复制金额'), findsOneWidget);
      expect(find.text('复制支付链接'), findsNothing);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text(info['token'] as String), findsOneWidget);
      expect(find.byTooltip('咨询这笔订单'), findsOneWidget);
      current = const Invoice(InvoiceState.confirming);
      await tester.ensureVisible(find.text('我已转账，查询到账'));
      await tester.tap(find.text('我已转账，查询到账'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(find.textContaining('请勿重复转账'), findsOneWidget);
      current = order.verify(details, info, 1200);
      await tester.tap(find.text('重新查询'));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  test('Photo references hidden, authors and times retained', () {
    final d = DemoDesk()
      ..messages
          .add({'message': '已收到\n[图片 ${'a' * 24}]', 'id': 1, 'is_me': false});
    final m = d.room.messages.single;
    expect(m.id, 1);
    expect(m.mine, false);
    expect(m.hasPhotos, true);
    expect(m.text, '已收到');
    d.dispose();
  });
  for (final width in [320.0, 1200.0]) {
    testWidgets(
        '${width}px: send directly, keep history and compose an order question',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 720);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final d = DemoDesk();
      await t.pumpWidget(MaterialApp(
          home: OnlineSupportPage(conversation: d, orderNumber: 'ORDER42')));
      await t.pumpAndSettle();
      expect(find.textContaining('工单'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byTooltip('添加图片'), findsOneWidget);
      expect(d.posts, 0);
      await t.enterText(find.byType(TextField), '请核对');
      await t.tap(find.text('附上订单号'));
      await t.pumpAndSettle();
      expect(d.posts, 0);
      await t.pump();
      await t.tap(find.byTooltip('发送消息'));
      await t.pumpAndSettle();
      expect(d.posts, 1);
      expect(d.messages.single['message'], '订单号 ORDER42\n请核对');
      expect(find.textContaining('等待客服回复'), findsOneWidget);
      expect(d.request, hasLength(32));
      d.messages.add({'id': 2, 'message': '我来帮你核对', 'is_me': false});
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.text('我来帮你核对'), findsOneWidget);
      d.closed = true;
      await t.tap(find.byTooltip('刷新消息'));
      await t.pumpAndSettle();
      expect(find.textContaining('上次对话已结束'), findsOneWidget);
      await t.enterText(find.byType(TextField), '新的问题');
      await t.pump();
      await t.tap(find.byTooltip('发送消息'));
      await t.pumpAndSettle();
      expect(d.posts, 2);
      expect(d.messages.length, 1);
      d.fail = true;
      await t.enterText(find.byType(TextField), '请保留草稿');
      await t.pump();
      await t.tap(find.byTooltip('发送消息'));
      await t.pumpAndSettle();
      expect(find.text('请保留草稿'), findsOneWidget);
      expect(find.textContaining('未能确认送达'), findsOneWidget);
      expect(d.posts, 3);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}

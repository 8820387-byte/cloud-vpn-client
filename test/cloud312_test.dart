import 'package:fl_clash/xboard/features/s5/s5_models.dart';
import 'package:fl_clash/xboard/features/s5/visible_orders.dart';
import 'package:fl_clash/xboard/features/s5/personal_s5_page.dart';
import 'package:fl_clash/xboard/features/shared/widgets/cloud_connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Expired orders disappear without removing pending or active orders', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final orders = [
      for (final r in [('old','已开通',now-1), ('legacy','已到期',null),('past','已过期',now+3600),
                        ('new','待开通',null),('current','已开通',now+500)])
        S5Order.fromJson({'region':r.$1,'state':r.$2,'expires':r.$3}),
    ];
    Widget view(List<S5Order> all) => MaterialApp(home: VisibleOrders(orders:all,builder: (_,shown) =>
      Text(shown.isEmpty ? 'none' : shown.map((e)=>e.title).join('/'))));
    await tester.pumpWidget(view(orders));
    expect(find.text('new/current'), findsOneWidget);
    await tester.pumpWidget(view(orders.take(3).toList()));
    expect(find.text('none'),findsOneWidget);
    expect(orders.length,5);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Window gutters stay narrow before and after the desktop breakpoint', (tester) async {
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [680.0,735.0,1024.0]) {
      tester.view.physicalSize=Size(width,720);
      await tester.pumpWidget(const MaterialApp(home:Scaffold(body:CloudHomeLayout(
        desktop:true,connection:Text('connect'),route:Text('route'),modes:Text('modes'),
        intelligent:Text('media'),passport:Text('orders'),notice:Text('news'),usage:Text('usage')))));
      await tester.pumpAndSettle();
      final pos=tester.getTopLeft(find.text('media'));
      if(width>=700) {
        expect(pos.dx,greaterThan(width/2));
        expect(pos.dy,lessThan(22));
      } else {
        expect(pos.dx,lessThan(25));
        expect(pos.dy,greaterThan(40));
      }
      expect(tester.takeException(),isNull);
    }
  });

  testWidgets('Personal proxy adapts and edits clear consent', (tester) async {
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final (width,scale) in [(820.0,1.0),(320.0,1.6),(740.0,1.2)]) {
      tester.view.physicalSize=Size(width,1100);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness:width<600?Brightness.dark:Brightness.light),
        home: MediaQuery(data: MediaQueryData(size:Size(width,1100),textScaler:TextScaler.linear(scale)),
        child: PersonalS5Form(remaining:'100 GB',start:(_,__,___,____,_____,______,_______)async{},stop:()async{}))));
      await tester.pumpAndSettle();
      final proxy=tester.getTopLeft(find.text('代理信息'));
      final options=tester.getTopLeft(find.text('连接选项'));
      if (width>=740) {
        expect(options.dx,greaterThan(width/2));
      } else {
        expect(options.dy,greaterThan(proxy.dy));
      }
      if(width==820) {
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value,isTrue);
        await tester.enterText(find.byType(TextField).first,'proxy.example.org');
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value,isFalse);
      }
      expect(tester.takeException(),isNull);
    }
  });
}

import 'package:fl_clash/xboard/features/s5/s5_models.dart';
import 'package:fl_clash/xboard/features/s5/s5_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final data = <String, dynamic>{
    'region': '测试地区',
    'state': '已开通',
    's5_info': {'shared': false},
    's5': {
      'host': 'test.invalid',
      'port': 1080,
      'username': 'a@b',
      'password': 'a:b'
    },
  };
  test('only active, individually allocated credentials may be copied', () {
    final one = S5Order.fromJson(data);
    expect(one.connection(uri: true), 'socks5://a%40b:a%3Ab@test.invalid:1080');
    for (final change in <Map<String, dynamic>>[
      {'state': '待开通'},
      {'expires': 1},
      {'expires': 'bad'},
      {'s5_info': null},
      {
        's5_info': {'shared': true}
      },
      {'s5': null}
    ]) {
      final unavailable = S5Order.fromJson({...data, ...change});
      expect(unavailable.connection(uri: true), isNull);
      expect(unavailable.connection(uri: false), isNull);
    }
  });
  test('dedicated catalog matches site prices, bandwidth and terms', () {
    expect(
        regionPrices.keys, ['美国 · 随机城市', '日本 · 随机城市', '韩国', '新加坡', '台湾', '香港']);
    expect(regionPrices.values, [35, 62, 62, 62, 62, 62]);
    expect(s5Durations, [1, 3, 12]);
    expect(s5Tiers, {1: '10M', 2: '20–200M'});
  });
  test('previous purchases keep the recorded region and bandwidth', () {
    for (final name in ['50M带宽', '100-200M带宽']) {
      final order =
          S5Order.fromJson({...data, 'region': '英国', 'bandwidth': name});
      expect(order.title, '英国');
      expect(order.bandwidth, name);
      expect(order.canCopy, isTrue);
    }
  });
  test('unsupported regions and tiers cannot reach checkout', () async {
    final service = S5Service();
    addTearDown(service.dispose);
    for (final (region, tier) in [('英国', 1), ('香港', 3)]) {
      await expectLater(
        service.create(region: region, tier: tier, months: 1, note: ''),
        throwsA(
            isA<S5Error>().having((e) => e.message, 'message', '请选择地区、带宽和时长。')),
      );
    }
  });
  test('only fulfilled payment states count as success', () {
    for (final s in ['waiting', 'expired', 'failed', 'cancelled', null]) {
      expect(paymentComplete(s), isFalse);
    }
    expect(paymentComplete('ready'), isTrue);
    expect(paymentComplete('claimed'), isTrue);
  });
}

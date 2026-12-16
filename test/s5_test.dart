import 'package:fl_clash/xboard/features/s5/s5_models.dart';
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
    expect(regionPrices.length, 51);
    expect(regionPrices['美国 · 随机城市'], 35);
    expect(regionPrices['日本 · 随机城市'], 62);
    expect(s5Durations, [1, 3, 12]);
    expect(s5Tiers.keys, [1, 2, 3]);
  });
  test('only fulfilled payment states count as success', () {
    for (final s in ['waiting', 'expired', 'failed', 'cancelled', null]) {
      expect(paymentComplete(s), isFalse);
    }
    expect(paymentComplete('ready'), isTrue);
    expect(paymentComplete('claimed'), isTrue);
  });
}

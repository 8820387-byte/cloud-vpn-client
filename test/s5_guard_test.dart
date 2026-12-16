import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group, Proxy;
import 'package:fl_clash/xboard/features/s5/s5_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final epoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final now = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
  final source = {
    'version': 1,
    'state': 'verified',
    'exit_ip': '192.0.2.12',
    'checked_at': epoch - 10,
    'valid_until': epoch + 200,
    'candidates': [
      {'name': 'A', 'front_name': 'Tokyo', 'ok': true, 'ms': 41},
      {'name': 'B', 'front_name': 'Osaka', 'ok': true},
      {'name': 'C', 'ok': false}
    ]
  };
  S5Order order({Map guard = const {}, Map row = const {}}) =>
      S5Order.fromJson({
        'id': 7,
        'state': '已开通',
        'expires': epoch + 800,
        's5_guard': {...source, ...guard},
        ...row
      });
  const selector = Group(
      name: 'GLOBAL',
      type: GroupType.Selector,
      all: [Proxy(name: 'self', type: 'Fallback')]);
  const bundle = Group(name: 'self', type: GroupType.Fallback, now: 'B', all: [
    Proxy(name: 'B', type: 'Hysteria2'),
    Proxy(name: 'A', type: 'Hysteria2')
  ]);

  test('legacy acceleration does not imply direct credentials', () {
    final original = order(row: {
      's5': {'host': 'test.invalid', 'port': 1234}
    });
    expect(original.exitIp, '192.0.2.12');
    expect(original.canCopy, isFalse);
    expect(original.canAccelerate, isTrue);
    expect(original.guard!.entries.keys, ['A', 'B']);
    expect(original.guard!.entries['A']?.ms, 41);
    expect(original.guard!.match([selector, bundle], now), bundle);
    expect(order(row: {'s5_guard': null}).canAccelerate, isFalse);
  });

  test('only fresh, correct and unambiguous observations are eligible', () {
    final original = order();
    expect(original.guard!.verifiedAt(original.guard!.validUntil!), isFalse);
    for (final guard in [
      {'version': 2},
      {'valid_until': epoch},
      {'checked_at': epoch + 120},
      {'state': 'blocked'},
      {'state': 'checking'},
      {'exit_ip': 'not-an-address'},
      {'exit_ip': '127.0.0.1'},
      {'exit_ip': '::'},
      {'candidates': null},
      {
        'candidates': [
          {'name': 'A', 'ok': true}
        ]
      },
      {
        'candidates': [
          {'name': 'A', 'ok': true},
          {'name': 'B', 'ok': true},
          {'name': 'A', 'ok': false}
        ]
      },
      {
        'candidates': [
          {'name': 'A', 'ok': true},
          {'name': 'B', 'ok': 1}
        ]
      }
    ]) {
      expect(order(guard: guard).canAccelerate, isFalse);
    }
    for (final change in [
      {'id': null},
      {'state': '待开通'},
      {'expires': 1},
      {'expires': null},
      {
        's5_info': {'exit_ip': '192.0.2.7'}
      }
    ]) {
      expect(order(row: change).canAccelerate, isFalse);
    }
    expect(
        order(guard: {
          'exit_ip': '2001:db8::1'
        }, row: {
          's5_info': {'exit_ip': '2001:db8:0:0:0:0:0:1'}
        }).canAccelerate,
        isTrue);
  });

  test('refresh keeps order, assigned exit and approved candidate set', () {
    final original = order();
    expect(original.matchesRefresh(order()), isTrue);
    expect(original.matchesRefresh(order(row: {'id': 8})), isFalse);
    expect(original.matchesRefresh(order(guard: {'exit_ip': '192.0.2.10'})),
        isFalse);
    expect(
        original.matchesRefresh(order(guard: {
          'candidates': [
            {'name': 'A', 'ok': true},
            {'name': 'C', 'ok': true}
          ]
        })),
        isFalse);
  });

  test('fail closed on stale, mixed, nested or ambiguous fallback groups', () {
    final guard = order().guard!;
    final a = bundle.all.last;
    final b = bundle.all.first;
    const failed = Proxy(name: 'C', type: 'Hysteria2');
    for (final groups in [
      [bundle],
      [selector],
      [selector, bundle, bundle.copyWith(name: 'another')],
      [selector, bundle.copyWith(now: 'C')],
      [selector, bundle.copyWith(type: GroupType.Selector)],
      [
        selector,
        bundle.copyWith(all: [b, b])
      ],
      [
        selector,
        bundle.copyWith(all: [a, b, failed])
      ],
      [
        selector,
        bundle.copyWith(all: [b, failed])
      ],
      [
        selector,
        bundle.copyWith(all: [a.copyWith(type: 'Direct'), b])
      ],
      [
        selector,
        bundle.copyWith(all: [a.copyWith(type: 'Selector'), b])
      ],
      [selector.copyWith(all: []), bundle],
      [selector.copyWith(type: GroupType.Fallback), bundle],
    ]) {
      expect(guard.match(groups, now), isNull);
    }
    expect(guard.match([selector, bundle], guard.validUntil!), isNull);
  });
}

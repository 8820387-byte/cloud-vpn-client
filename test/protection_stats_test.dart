import 'package:fl_clash/common/connection_scene.dart';
import 'package:fl_clash/common/protection_stats.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'a saved route is always a named proxy and never an untrusted direct switch',
      () {
    for (final invalid in [
      'not json',
      '{}',
      '["name","direct","jp",true]',
      '["name","rule","DIRECT",true]',
      '["","global","x",true]'
    ]) {
      expect(ConnectionScene.parse(invalid), isNull);
    }
    const item = ConnectionScene('工作', Mode.rule, '🚀 自动选择', true);
    final decoded = ConnectionScene.parse(item.encode());
    expect(decoded?.encode(), item.encode());
  });
  test('count only explicit rejections and exact domain boundaries', () {
    expect(ProtectionStats.rejected('AD.DoubleClick.Net.', ['REJECT']), true);
    expect(ProtectionStats.rejected('notdoubleclick.net', ['REJECT']), false);
    expect(ProtectionStats.rejected('doubleclick.net', ['DIRECT']), false);
    expect(ProtectionStats.rejected('example.org', ['REJECT']), false);
    expect(ProtectionStats.rejected('doubleclick.net.example.org', ['REJECT']),
        false);
    expect(ProtectionStats.day(DateTime(2026, 12, 19, 23, 59)), '2026-12-19');
    expect(ProtectionStats.day(DateTime(2026, 12, 20, 0, 1)), '2026-12-20');
  });
  test('translated errors never reproduce diagnostic input', () {
    for (final key in [
      'timeout',
      'permission denied',
      'certificate',
      'lookup ',
      'network is down',
      'refused',
      'unexpected'
    ]) {
      expect(friendlyNetworkError('$key test.invalid'),
          isNot(contains('test.invalid')));
    }
  });
}

import 'dart:convert';

import 'package:fl_clash/clash/core.dart';
import 'package:fl_clash/clash/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final handover = DateTime.utc(2026, 12, 19, 9);

Map<String, Object> connection(String id, String protocol, int relativeMs) => {
      'id': id,
      'start':
          handover.add(Duration(milliseconds: relativeMs)).toIso8601String(),
      'chains': ['Cloud'],
      'metadata': {
        'uid': 0,
        'network': protocol,
        'sourceIP': '',
        'sourcePort': '',
        'destinationIP': '',
        'destinationPort': '',
        'host': '',
        'process': '',
        'remoteDestination': '',
      },
    };

class _Bridge extends ClashHandlerInterface {
  final sent = <String>[];
  final closed = <String>[];
  int code = 0;
  String reply = 'resetConnectionsMethod';
  bool ok = true;
  bool silent = false;
  void Function()? onReset;
  void Function()? onClose;

  @override
  void sendMessage(String message) {
    final request = jsonDecode(message) as Map;
    final method = request['method'] as String;
    sent.add(method);
    Object data;
    var resultMethod = method;
    switch (method) {
      case 'resetConnectionsMethod':
        if (silent) return;
        onReset?.call();
        resultMethod = reply;
        data = ok;
        break;
      case 'getConnections':
        data = jsonEncode({
          'connections': [
            connection('old', 'udp', -1),
            connection('download', 'tcp', -1000),
            connection('boundary', 'UDP', 0),
            connection('fresh', 'udp', 1),
          ],
        });
        break;
      case 'closeConnection':
        closed.add(request['data'] as String);
        onClose?.call();
        data = true;
        break;
      default:
        fail('Unexpected core command: $method');
    }
    handleResult(ActionResult.fromJson({
      'id': request['id'],
      'method': resultMethod,
      'code': code,
      'data': data,
    }));
  }

  @override
  bool destroy() => true;
  @override
  Future<bool> preload() async => true;
  @override
  void reStart() {}
}

void main() {
  test('wire round trip closes only UDP sessions from the old network',
      () async {
    final bridge = _Bridge();
    final core = ClashCore.withInterface(bridge);
    expect(await core.refreshNetwork(handover, () => true), isTrue);
    expect(bridge.sent, [
      'resetConnectionsMethod',
      'getConnections',
      'closeConnection',
      'closeConnection',
    ]);
    expect(bridge.closed, ['old', 'boundary']);
  });

  test('a different reply, error or negative ack cannot trigger cleanup',
      () async {
    for (final bridge in [
      _Bridge()..reply = 'getIsInit',
      _Bridge()..code = -1,
      _Bridge()..ok = false,
    ]) {
      final core = ClashCore.withInterface(bridge);
      expect(await core.refreshNetwork(handover, () => true), isFalse);
      expect(bridge.sent, ['resetConnectionsMethod']);
    }
  });

  test('obsolete jobs never read or continue closing sessions', () async {
    var active = true;
    final bridge = _Bridge()..onReset = () => active = false;
    final core = ClashCore.withInterface(bridge);
    expect(await core.refreshNetwork(handover, () => active), isFalse);
    expect(bridge.sent, ['resetConnectionsMethod']);
    bridge.onReset = null;
    bridge.onClose = () => active = false;
    active = true;
    expect(await core.refreshNetwork(handover, () => active), isFalse);
    expect(bridge.closed, ['old']);
  });

  testWidgets('unresponsive reset fails in three seconds without cleanup',
      (tester) async {
    final bridge = _Bridge()..silent = true;
    final result =
        ClashCore.withInterface(bridge).refreshNetwork(handover, () => true);
    await tester.pump(const Duration(seconds: 3));
    expect(await result, isFalse);
    expect(bridge.sent, ['resetConnectionsMethod']);
    await tester.pump(const Duration(seconds: 1));
    expect(bridge.callbackCompleterMap, isEmpty);
  });
}

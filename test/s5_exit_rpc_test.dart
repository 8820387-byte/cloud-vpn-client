import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/clash/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/core.dart';
import 'package:flutter_test/flutter_test.dart';

class _Core extends ClashHandlerInterface {
  Object? reply;
  ResultType code = ResultType.success;
  ActionMethod response = ActionMethod.verifyS5Exit;
  late Action request;

  @override
  Future<T> invoke<T>({
    required ActionMethod method,
    dynamic data,
    Duration? timeout,
    FutureOr<T> Function()? onTimeout,
    T? defaultValue,
  }) =>
      super.invoke<T>(
        method: method,
        data: data,
        timeout: const Duration(milliseconds: 10),
        onTimeout: onTimeout,
      );

  @override
  void sendMessage(String message) {
    request = Action.fromJson(jsonDecode(message));
    if (reply == null) return;
    handleResult(ActionResult(
      method: response,
      code: code,
      id: request.id,
      data: reply,
    ));
  }

  @override
  bool destroy() => true;
  @override
  Future<bool> preload() async => true;
  @override
  void reStart() {}
}

void main() {
  Future<bool> probe(_Core core) => core.verifyS5Exit(
        groupName: '🔒 我的独享',
        expectedIp: '203.0.113.42',
        entries: const ['🔒 独享 · A', '🔒 独享 · B'],
      );

  test('S5 exit RPC sends only the group, pin and authorized candidates',
      () async {
    final core = _Core()..reply = true;
    expect(await probe(core), isTrue);
    expect(core.request.method, ActionMethod.verifyS5Exit);
    expect(jsonDecode(core.request.data), {
      'group': '🔒 我的独享',
      'expected_ip': '203.0.113.42',
      'entries': ['🔒 独享 · A', '🔒 独享 · B'],
    });
  });

  test('old core, rejection, invalid response and RPC error fail closed',
      () async {
    expect(await probe(_Core()), isFalse);
    expect(await probe(_Core()..reply = false), isFalse);
    expect(await probe(_Core()..reply = 'true'), isFalse);
    final failed = _Core()
      ..reply = true
      ..code = ResultType.error;
    expect(await probe(failed), isFalse);
    final unrelated = _Core()
      ..reply = true
      ..response = ActionMethod.getIsInit;
    expect(await probe(unrelated), isFalse);
  });
}

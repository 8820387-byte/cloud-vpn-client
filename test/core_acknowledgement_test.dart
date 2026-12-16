import 'dart:async';

import 'package:fl_clash/clash/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Exercise the actual RPC completion path without launching a native core.
class _TestCore extends ClashHandlerInterface {
  String? reply;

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
        timeout: const Duration(milliseconds: 5),
        onTimeout: onTimeout,
        defaultValue: defaultValue,
      );

  @override
  void sendMessage(String message) {
    if (reply != null) callbackCompleterMap.values.last.complete(reply);
  }

  @override
  bool destroy() => true;
  @override
  Future<bool> preload() async => true;
  @override
  void reStart() {}
}

void main() {
  const choice = ChangeProxyParams(groupName: 'GLOBAL', proxyName: 'US');
  const update = UpdateParams(
    tun: Tun(),
    mixedPort: 7890,
    allowLan: false,
    findProcessMode: FindProcessMode.off,
    mode: Mode.global,
    logLevel: LogLevel.info,
    ipv6: false,
    tcpConcurrent: true,
    externalController: ExternalControllerStatus.close,
    unifiedDelay: true,
  );
  test('An absent reply cannot confirm the selected route or a profile',
      () async {
    final core = _TestCore();
    final timeout = throwsA(isA<TimeoutException>());
    await expectLater(core.changeProxy(choice), timeout);
    await expectLater(core.updateConfig(update), timeout);
    await expectLater(core.validateConfig(''), timeout);
    await expectLater(
      core.setupConfig(
          const SetupParams(config: {}, selectedMap: {}, testUrl: '')),
      timeout,
    );
    expect(await core.closeConnections(), isFalse);
  });

  test('Native success and rejection are preserved', () async {
    final core = _TestCore()..reply = '';
    expect(await core.changeProxy(choice), isEmpty);
    core.reply = 'rejected';
    expect(await core.changeProxy(choice), 'rejected');
  });
}

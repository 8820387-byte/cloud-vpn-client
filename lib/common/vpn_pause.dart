import 'dart:async';
import 'personal_s5.dart';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state.dart';
import 'preferences.dart';

class PauseCountdown extends ValueNotifier<int?> {
  PauseCountdown(this.onElapsed) : super(null);
  final Future<void> Function() onElapsed;
  Timer? _timer;
  DateTime? _until;
  SharedPreferences? _prefs;
  static const _key = 'cloud3PauseUntil';

  Future<bool> restore() async {
    _prefs = await preferences.sharedPreferencesCompleter.future;
    final ms = _prefs?.getInt(_key);
    if (ms == null) return false;
    if (globalState.isStart) {
      cancel();
      return false;
    }
    start(DateTime.fromMillisecondsSinceEpoch(ms));
    return true;
  }

  Future<void> schedule(Duration duration) async {
    _prefs = await preferences.sharedPreferencesCompleter.future;
    final until = DateTime.now().add(duration);
    start(until);
    try {
      if (await _prefs?.setInt(_key, until.millisecondsSinceEpoch) != true) {
        globalState.showNotifier('暂停计时未保存，请保持应用运行');
      }
    } catch (_) {
      globalState.showNotifier('暂停计时未保存，请保持应用运行');
    }
  }

  void start(DateTime until) {
    _timer?.cancel();
    _until = until;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    tick();
  }

  void tick([DateTime? now]) {
    if (_until == null) return;
    final ms = _until!.difference(now ?? DateTime.now()).inMilliseconds;
    if (ms > 0) {
      value = (ms + 999) ~/ 1000;
      return;
    }
    cancel();
    unawaited(onElapsed());
  }

  void cancel() {
    _timer?.cancel();
    _until = null;
    value = null;
    if (_prefs?.containsKey(_key) == true) {
      unawaited(_prefs!.remove(_key).catchError((Object _) => false));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final vpnPause = PauseCountdown(() async {
  await switchConnection(null, resume: true);
});

enum ConnectionPhase { starting, stopping, restarting }

final connectionTransition = ValueNotifier<ConnectionPhase?>(null);

Future<bool> switchConnection(BuildContext? context,
    {bool reconnect = false,
    Duration? pause,
    bool resume = false,
    bool trustedPause = false}) async {
  if (connectionTransition.value != null) return false;
  if (PersonalS5.active.value && (pause != null || reconnect || resume)) {
    globalState.showNotifier('自带 S5 仅本次连接有效，请从我的账户重新连接。');
    return false;
  }
  final stop = globalState.isStart;
  if (trustedPause && !stop) return false;
  if ((resume && stop) || (pause != null && !stop)) return false;
  final start = reconnect || !stop;
  connectionTransition.value = reconnect
      ? ConnectionPhase.restarting
      : start
          ? ConnectionPhase.starting
          : ConnectionPhase.stopping;
  try {
    final controller = globalState.appController;
    if (stop) {
      await controller.updateStatus(false);
      if (globalState.isStart) throw StateError('stop');
      if (pause != null) await vpnPause.schedule(pause);
    }
    if (start) {
      try {
        await controller.updateStatus(true);
        if (!globalState.isStart) throw StateError('start');
      } catch (_) {
        // handleStart sets startTime before the native listener is ready.
        if (globalState.isStart) await controller.updateStatus(false);
        rethrow;
      }
    }
    return true;
  } catch (_) {
    if (context == null) {
      globalState.showNotifier('自动恢复失败，请检查 VPN 权限或更换节点后重新连接。');
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            start ? '连接失败，请检查 VPN 权限、刷新订阅或更换节点后重试。' : '断开失败，请检查系统 VPN 状态。'),
      ));
    }
    return false;
  } finally {
    connectionTransition.value = null;
  }
}

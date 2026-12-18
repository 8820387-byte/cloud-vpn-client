import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../state.dart';
import '../models/config.dart';
import 'network_protection.dart';
import 'preferences.dart';
import 'vpn_pause.dart';

enum WifiDecision { keep, pause, resume }

WifiDecision wifiDecision({
  required bool paired,
  required bool matching,
  required bool running,
  required bool pausedByRule,
  required bool lockedOrUnknown,
  required bool dedicated,
  required bool busy,
}) {
  if (busy) return WifiDecision.keep;
  if (pausedByRule && !running && (!paired || !matching || dedicated)) {
    return WifiDecision.resume;
  }
  if (paired &&
      matching &&
      running &&
      !pausedByRule &&
      !lockedOrUnknown &&
      !dedicated) {
    return WifiDecision.pause;
  }
  return WifiDecision.keep;
}

class TrustedWifi {
  static const _fingerprint = 'cloud.trustedWifi.v1';
  static const _paused = 'cloud.trustedWifi.paused.v1';
  static const _channel = MethodChannel('app');
  static Timer? _settle;
  static int _epoch = 0;
  static bool _changing = false;
  static bool _seenHome = false;

  static Future<String?> _identity() async {
    try {
      final value = await _channel.invokeMethod<String>('wifiFingerprint');
      return value != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(value)
          ? value
          : null;
    } on Exception {
      return null;
    }
  }

  static Future<bool> isPaired() async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    return prefs?.containsKey(_fingerprint) ?? false;
  }

  static Future<bool> pair(bool enabled) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (prefs == null) return false;
    if (enabled) {
      if (!await NetworkProtection.androidAction('requestWifiAccess')) {
        return false;
      }
      final id = await _identity();
      if (id == null || !await prefs.setString(_fingerprint, id)) return false;
    } else if (!await prefs.remove(_fingerprint)) {
      return false;
    }
    _seenHome = false;
    schedule();
    return true;
  }

  static void cancel() {
    _settle?.cancel();
    ++_epoch;
  }

  static void schedule() {
    if (!Platform.isAndroid) return;
    cancel();
    final epoch = _epoch;
    _settle = Timer(const Duration(milliseconds: 950), () async {
      try {
        await _check(epoch);
      } on Exception {
        if (epoch == _epoch) {
          globalState.showNotifier('无法应用 Wi-Fi 自动化，请检查 VPN 状态。');
        }
      }
    });
  }

  static Future<void> _check(int epoch) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (prefs == null || _changing || epoch != _epoch) return;
    final saved = prefs.getString(_fingerprint);
    final paused = prefs.getBool(_paused) == true;
    if (saved == null && !paused) return;
    final current = await _identity();
    final matched = saved != null && saved == current;
    final lock =
        matched ? await NetworkProtection.status() : AndroidProtection.unknown;
    if (epoch != _epoch) return;
    final running = globalState.isStart;
    final profile = globalState.config.currentProfile;
    final sensitive =
        profile == null || globalState.appController.hasDedicatedRoute;
    final decision = wifiDecision(
        paired: saved != null,
        matching: matched,
        running: running,
        pausedByRule: paused,
        lockedOrUnknown: lock != AndroidProtection.off,
        dedicated: sensitive,
        busy: connectionTransition.value != null || vpnPause.value != null);
    if (!matched) _seenHome = false;
    if (paused && running) {
      await prefs.remove(_paused);
      _seenHome = matched;
      return;
    }
    _changing = true;
    try {
      if (decision == WifiDecision.pause && !_seenHome) {
        if (!await prefs.setBool(_paused, true)) return;
        if (await _identity() != saved ||
            epoch != _epoch ||
            !globalState.isStart ||
            globalState.appController.hasDedicatedRoute ||
            globalState.config.currentProfile?.id != profile?.id) {
          await prefs.remove(_paused);
          return;
        }
        _seenHome = true;
        if (!await switchConnection(null, trustedPause: true)) {
          await prefs.remove(_paused);
        } else {
          globalState.showNotifier('已连接信任的 Wi-Fi，VPN 已暂停。');
        }
      } else if (decision == WifiDecision.resume && profile != null) {
        if (await switchConnection(null, resume: true)) {
          await prefs.remove(_paused);
        }
      }
    } finally {
      _changing = false;
      if (epoch != _epoch) schedule();
    }
  }
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'preferences.dart';

final wifiLogin = WifiLoginMonitor(NetworkProtection.wifiLoginRequired);

/// A missing OS response must never count as a successful sign-in.
class WifiLoginMonitor extends ValueNotifier<bool> {
  WifiLoginMonitor(this.read) : super(false);
  final Future<bool?> Function() read;
  Timer? _timer;
  int _generation = 0;
  static const _delays = [2, 4, 8, 16];

  void cancel() {
    ++_generation;
    _timer?.cancel();
  }

  void schedule() {
    cancel();
    _timer = Timer(const Duration(milliseconds: 700), check);
  }

  Future<bool?> check({int attempt = 0}) async {
    cancel();
    final generation = _generation;
    bool? pending;
    try {
      pending = await read().timeout(const Duration(seconds: 3));
    } on Exception {
      // Keep a previously visible notice if Android cannot be queried.
    }
    if (generation != _generation) return null;
    if (pending != null) value = pending;
    if (generation != _generation) return null;
    if ((value || pending == null) && attempt < _delays.length) {
      _timer = Timer(Duration(seconds: _delays[attempt]),
          () => check(attempt: attempt + 1));
    }
    return pending;
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}

enum AndroidProtection { unknown, off, always, locked }

class NetworkProtection {
  static const _channel = MethodChannel('app');
  static const _strict = 'cloud.strictRoute.v1';

  static Future<AndroidProtection> status() async {
    try {
      final value = await _channel.invokeMethod<String>('vpnProtectionState');
      return AndroidProtection.values.firstWhere((v) => v.name == value,
          orElse: () => AndroidProtection.unknown);
    } on Exception {
      return AndroidProtection.unknown;
    }
  }

  static Future<bool?> wifiLoginRequired() =>
      _channel.invokeMethod<bool>('needsWifiLogin');

  static Future<bool> androidAction(String action) async {
    try {
      return await _channel.invokeMethod<bool>(action) == true;
    } on Exception {
      return false;
    }
  }

  static Future<bool?> readStrict() async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    final value = prefs?.get(_strict);
    return value is bool ? value : null;
  }

  static Future<void> saveStrict(bool? value) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    final ok = value == null
        ? await prefs?.remove(_strict)
        : await prefs?.setBool(_strict, value);
    if (ok != true) throw StateError('save');
  }

  static void patchTun(Map tun, bool? strict) {
    // Leave a provider's defaults untouched until the user explicitly opts in/out.
    if (strict != null) tun['strict-route'] = strict;
  }
}

/// One retry sequence per physical-network change. Never starts or stops VPN.
class NetworkRecovery {
  NetworkRecovery(
      {required this.active,
      required this.refresh,
      required this.onFailure,
      this.verify,
      this.wait = Future<void>.delayed});

  final bool Function() active;
  final Future<bool> Function() refresh;
  final void Function() onFailure;
  final Future<bool> Function()? verify;
  final Future<void> Function(Duration) wait;
  int _epoch = 0;
  static const delays = [2, 4, 8, 16];

  void cancel() => ++_epoch;

  Future<void> changed() async {
    final epoch = ++_epoch;
    for (var i = 0; i <= delays.length; i++) {
      if (i > 0) {
        if (_epoch != epoch || !active()) return;
        await wait(Duration(seconds: delays[i - 1]));
      }
      if (_epoch != epoch || !active()) return;
      try {
        if (!await refresh()) continue;
        if (_epoch != epoch || !active()) return;
        if (verify == null || await verify!()) return;
      } on Exception {
        // The engine can briefly be unavailable during a network transition.
      }
    }
    if (_epoch == epoch && active()) onFailure();
  }
}

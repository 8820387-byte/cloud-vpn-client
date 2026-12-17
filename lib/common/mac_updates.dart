import 'dart:async';

import 'package:flutter/services.dart';

/// All checks use Sparkle. The remote XBoard JSON endpoint cannot supply
/// architecture or authenticate packages, so it is never a fallback on macOS.
class MacUpdates {
  MacUpdates({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('cloud/macos_updates');

  final MethodChannel _channel;
  bool _bound = false;
  bool _preparing = false;
  Future<String>? _request;
  bool get preparing => _preparing;

  Future<bool> configure(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>('configure', enabled) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> check() async {
    await _channel.invokeMethod<void>('check');
  }

  Future<bool> requestQuit() async {
    if (!_bound) return false;
    try {
      return await _channel.invokeMethod<bool>('quit') == true;
    } on MissingPluginException {
      return false;
    }
  }

  void bind({
    required bool Function() connected,
    required Future<void> Function() save,
    required Future<bool> Function() networkReady,
    required Future<void> Function() shutdown,
    Future<void> Function(String version, int build)? snapshot,
  }) {
    _bound = true;
    _channel.setMethodCallHandler((call) async {
      final explicitQuit = call.method == 'prepareQuit';
      if (!explicitQuit && call.method != 'prepareInstall') {
        throw MissingPluginException();
      }
      return _request ??= _prepare(
          connected, save, networkReady, shutdown, explicitQuit, () async {
        if (snapshot == null) return;
        final data = call.arguments;
        if (data is! Map ||
            data['version'] is! String ||
            data['build'] is! String) {
          throw const FormatException('Missing Sparkle metadata');
        }
        await snapshot(
            data['version'] as String, int.parse(data['build'] as String));
      }).whenComplete(() => _request = null);
    });
  }

  void dispose() {
    _bound = false;
    _channel.setMethodCallHandler(null);
  }

  Future<String> _prepare(
    bool Function() connected,
    Future<void> Function() save,
    Future<bool> Function() networkReady,
    Future<void> Function() shutdown,
    bool explicitQuit,
    Future<void> Function() snapshot,
  ) async {
    if (_preparing) return 'ready';
    if (!explicitQuit && connected()) return 'connected';
    _preparing = true;
    var ready = false;
    try {
      await save().timeout(const Duration(seconds: 5));
      if (!await networkReady().timeout(const Duration(seconds: 10))) {
        return 'failed';
      }
      if (!explicitQuit && connected()) return 'connected';
      if (!explicitQuit) {
        try {
          await snapshot();
        } catch (_) {
          return 'review';
        }
        if (connected()) return 'connected';
      }
      // The native process owner bounds its exit wait. A second timeout
      // here would leave a detached shutdown racing a reconnect.
      await shutdown();
      ready = true;
      return 'ready';
    } catch (_) {
      return 'failed';
    } finally {
      if (!ready) _preparing = false;
    }
  }
}

/// macOS networksetup may still be restoring a previous switch. Wait for all
/// writes, and only allow replacement when the most recent restore succeeded.
class MacNetworkWrites {
  Future<bool> _last = Future.value(true);

  void submit(Future<bool> Function() change) {
    _last = _last.then((_) => change()).catchError((Object _) => false);
  }

  Future<bool> get settled async {
    while (true) {
      final current = _last;
      final ok = await current;
      if (identical(current, _last)) return ok;
    }
  }
}

final macUpdates = MacUpdates();
final macProxyWrites = MacNetworkWrites();
final macDnsWrites = MacNetworkWrites();

import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/mac_updates.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/mac_update_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cloud/macos_updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MacUpdates updates;

  Future<String> install(
      [String method = 'prepareInstall', Object? args]) async {
    final result = await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, args)),
      null,
    );
    return channel.codec.decodeEnvelope(result!) as String;
  }

  setUp(() {
    updates = MacUpdates(channel: channel);
  });

  tearDown(() {
    updates.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('manual check remains available with scheduling disabled', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}=${call.arguments}');
      return call.method == 'configure' ? true : null;
    });
    expect(await updates.configure(true), isTrue);
    expect(await updates.configure(false), isTrue);
    await updates.check();
    expect(calls, ['configure=true', 'configure=false', 'check=null']);
  });

  test('missing native configuration cannot block app startup', () async {
    expect(await updates.configure(true), isFalse);
  });

  test(
      'Sparkle must pass target metadata and persist the route before shutdown',
      () async {
    final calls = <String>[];
    updates.bind(
      connected: () => false,
      save: () async {
        calls.add('save');
      },
      snapshot: (version, build) async {
        calls.add('$version+$build');
      },
      networkReady: () async => true,
      shutdown: () async {
        calls.add('shutdown');
      },
    );
    expect(await install(), 'review');
    expect(updates.preparing, isFalse);
    expect(
        await install('prepareInstall', {'version': '2.6.3', 'build': '103'}),
        'ready');
    expect(calls, ['save', 'save', '2.6.3+103', 'shutdown']);
  });

  test(
      'a failed order check blocks replacement but cannot prevent regular quit',
      () async {
    int stops = 0;
    updates.bind(
      connected: () => false,
      save: () async {},
      snapshot: (_, __) async => throw StateError('pending review'),
      networkReady: () async => true,
      shutdown: () async {
        stops++;
      },
    );
    expect(
        await install('prepareInstall', {'version': '2.6.3', 'build': '103'}),
        'review');
    expect(stops, 0);
    expect(await install('prepareQuit'), 'ready');
    expect(stops, 1);
  });

  test('tray quit uses the native quit path once the Dart callback is bound',
      () async {
    expect(await updates.requestQuit(), isFalse);
    updates.bind(
      connected: () => false,
      save: () async {},
      networkReady: () async => true,
      shutdown: () async {},
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'quit');
      return true;
    });
    expect(await updates.requestQuit(), isTrue);
  });

  test('cancelled update cannot skip the next explicit quit safety checks',
      () async {
    var restored = false;
    var stopped = false;
    updates.bind(
      connected: () => true,
      save: () async {},
      networkReady: () async => restored,
      shutdown: () async {
        stopped = true;
      },
    );
    expect(await install(), 'connected');
    expect(await install('prepareQuit'), 'failed');
    expect(stopped, isFalse);
    restored = true;
    expect(await install('prepareQuit'), 'ready');
    expect(stopped, isTrue);
  });

  test('active tunnel refuses replacement without trying to stop it', () async {
    final events = <String>[];
    updates.bind(
      connected: () => true,
      save: () async => events.add('save'),
      networkReady: () async => true,
      shutdown: () async => events.add('shutdown'),
    );
    expect(await install(), 'connected');
    expect(events, isEmpty);
    expect(updates.preparing, isFalse);
    expect(await install('prepareQuit'), 'ready');
    expect(events, ['save', 'shutdown']);
  });

  test('incomplete restore, reconnect and save failure all cancel safely',
      () async {
    var connected = false;
    var pass = 0;
    var shutdowns = 0;
    updates.bind(
      connected: () => connected,
      save: () async {
        if (++pass == 1) throw StateError('disk');
      },
      networkReady: () async {
        if (pass == 3) connected = true;
        return pass > 2;
      },
      shutdown: () async {
        shutdowns++;
      },
    );
    expect(await install(), 'failed');
    expect(await install(), 'failed');
    expect(await install(), 'connected');
    expect(shutdowns, 0);
    expect(updates.preparing, isFalse);
    connected = false;
    expect(await install(), 'ready');
    expect(shutdowns, 1);
  });

  test('coalesces duplicate termination requests and waits for the core',
      () async {
    final stopped = Completer<void>();
    final events = <String>[];
    updates.bind(
      connected: () => false,
      save: () async => events.add('save'),
      networkReady: () async {
        events.add('network');
        return true;
      },
      shutdown: () async {
        events.add('stop');
        await stopped.future;
      },
    );
    final requests = [install(), install()];
    await Future<void>.delayed(Duration.zero);
    expect(updates.preparing, isTrue);
    expect(events, ['save', 'network', 'stop']);
    stopped.complete();
    expect(await Future.wait(requests), ['ready', 'ready']);
    expect(await install(), 'ready');
    expect(events, ['save', 'network', 'stop']);
  });

  test('failed shutdown never authorizes installation', () async {
    updates.bind(
      connected: () => false,
      save: () async {},
      networkReady: () async => true,
      shutdown: () async => throw StateError('busy'),
    );
    expect(await install(), 'failed');
    expect(updates.preparing, isFalse);
  });

  test('network writes are serialized, a failed restore is retryable',
      () async {
    final writes = MacNetworkWrites();
    final first = Completer<bool>();
    var restored = false;
    writes.submit(() => first.future);
    final pending = writes.settled;
    writes.submit(() async {
      restored = true;
      return true;
    });
    expect(restored, isFalse);
    first.complete(false);
    expect(await pending, isTrue);
    expect(restored, isTrue);
    writes.submit(() async => throw StateError('networksetup'));
    expect(await writes.settled, isFalse);
    writes.submit(() async => true);
    expect(await writes.settled, isTrue);
  });

  final key = base64Encode(List.filled(32, 255));
  final env = {
    'CLOUD_MAC_UPDATE_PUBLIC_KEY': key,
    'CLOUD_MAC_UPDATE_BASE_URL': 'https://example.com/stable/',
  };

  test('separate feeds for the Go core architectures, never the build host',
      () {
    for (final arch in ['arm64', 'amd64']) {
      final raw = macUpdateConfig(arch, 'stable', env);
      expect(raw, isNot(contains('//')));
      final config = raw.replaceAll(r'$()', '');
      expect(config, contains('https://example.com/stable/$arch/appcast.xml'));
      expect(config, contains(key));
    }
  });

  test('a pre-release never inherits stable settings or a stale build file',
      () {
    final empty = macUpdateConfig('arm64', 'pre', env);
    expect(empty, equals('CLOUD_UPDATE_PUBLIC_KEY =\nCLOUD_UPDATE_FEED =\n'));
    expect(
        macUpdateConfig('arm64', 'pre', {
          ...env,
          'CLOUD_MAC_PRE_UPDATE_PUBLIC_KEY': key,
          'CLOUD_MAC_PRE_UPDATE_BASE_URL': 'https://example.com/preview',
        }),
        contains('preview'));
  });

  test('reject partial keys, unexpected architectures and insecure feeds', () {
    for (final root in [
      'http://example.com',
      'https://user@example.com',
      'https://example.com/x?y',
      'https://example.com/../bad',
      'https://example.com/\nOTHER=x',
      r'https://example.com/$(INJECT)'
    ]) {
      expect(
          () => macUpdateConfig(
              'arm64', 'stable', {...env, 'CLOUD_MAC_UPDATE_BASE_URL': root}),
          throwsFormatException);
    }
    expect(
        () => macUpdateConfig('amd64', 'stable',
            {...env, 'CLOUD_MAC_UPDATE_PUBLIC_KEY': 'invalid'}),
        throwsFormatException);
    expect(
        () => macUpdateConfig('universal', 'stable', env), throwsArgumentError);
  });
}

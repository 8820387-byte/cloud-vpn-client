import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Authenticated CONNECT relay. The destination connection is always made by
/// the existing local proxy. Credentials and HTTP headers are never forwarded.
class LanShare {
  static final instance = LanShare();
  final address = ValueNotifier<String?>(null);
  final _peers = <Socket>{};
  ServerSocket? _server;
  Timer? _end;
  int _generation = 0;
  int _denied = 0;

  static bool isPrivate(InternetAddress ip) {
    if (ip.type != InternetAddressType.IPv4) return false;
    final b = ip.rawAddress;
    return b[0] == 10 ||
        b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
        b[0] == 192 && b[1] == 168;
  }

  static Future<List<String>> networks() async => [
        for (final link in await NetworkInterface.list(
            type: InternetAddressType.IPv4, includeLoopback: false))
          if (!RegExp('tun|virtual|vmware|docker|veth|hyper-v',
                  caseSensitive: false)
              .hasMatch(link.name))
            for (final ip in link.addresses)
              if (isPrivate(ip)) ip.address
      ];

  Future<void> start(InternetAddress local, int mixedPort, String password,
      bool Function() connected,
      {bool loopbackTest = false}) async {
    if ((!loopbackTest && !(await networks()).contains(local.address)) ||
        _server != null ||
        !connected() ||
        mixedPort <= 0 ||
        mixedPort > 65535 ||
        !(isPrivate(local) || loopbackTest && local.isLoopback) ||
        !RegExp(r'^[!-~]{12,64}$').hasMatch(password)) {
      throw StateError('unavailable');
    }
    final session = ++_generation;
    final expected = sha256.convert(utf8.encode('cloud:$password')).bytes;
    final server = await ServerSocket.bind(local, 0, backlog: 8);
    if (!connected() || session != _generation) {
      await server.close();
      throw StateError('changed');
    }
    _server = server;
    var lastCheck = 0;
    bool checking = false;
    Future<void> checkInterface() async {
      if (loopbackTest || checking || session != _generation) return;
      checking = true;
      try {
        final available = await networks().timeout(const Duration(seconds: 3));
        if (session == _generation && !available.contains(local.address)) {
          stop();
        }
      } catch (_) {
        if (session == _generation) stop();
      } finally {
        checking = false;
      }
    }

    _denied = 0;
    final subnet =
        local.address.substring(0, local.address.lastIndexOf('.') + 1);
    bool active() => session == _generation && connected();
    server.listen((client) {
      if (!active() ||
          _peers.length >= 24 ||
          !client.remoteAddress.address.startsWith(subnet)) {
        client.destroy();
        return;
      }
      _peers.add(client);
      unawaited(_handle(client, mixedPort, expected, active));
    }, onError: (_) {
      if (session == _generation) stop();
    });
    address.value = '${local.address}:${server.port}';
    final deadline = DateTime.now().add(const Duration(minutes: 30));
    _end = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!active() || DateTime.now().isAfter(deadline)) {
        stop();
        return;
      }
      if (++lastCheck >= 5) {
        lastCheck = 0;
        unawaited(checkInterface());
      }
    });
  }

  Future<String> _header(StreamIterator<Uint8List> input) async {
    final bytes = BytesBuilder(copy: false);
    while (await input.moveNext()) {
      bytes.add(input.current);
      if (bytes.length > 8192) break;
      final raw = latin1.decode(bytes.toBytes());
      if (raw.endsWith('\r\n\r\n') &&
          raw.indexOf('\r\n\r\n') == raw.length - 4) {
        return raw;
      }
    }
    throw const FormatException('invalid');
  }

  static bool _verify(String auth, List<int> expected) {
    if (!auth.startsWith('Basic ')) return false;
    try {
      final provided = sha256.convert(base64.decode(auth.substring(6))).bytes;
      int diff = 0;
      for (int i = 0; i < expected.length; ++i) {
        diff |= provided[i] ^ expected[i];
      }
      return diff == 0;
    } on FormatException {
      return false;
    }
  }

  Future<void> _pipe(StreamIterator<Uint8List> src, Socket dest) async {
    while (await src.moveNext()) {
      dest.add(src.current);
      await dest.flush();
    }
  }

  Future<void> _handle(Socket client, int port, List<int> expected,
      bool Function() active) async {
    Socket? upstream;
    final input = StreamIterator(client);
    const timeout = Duration(seconds: 6);
    try {
      final header = await _header(input).timeout(timeout);
      if (!active()) return;
      final auth = RegExp(r'^Proxy-Authorization: *([^\r\n]+)',
              multiLine: true, caseSensitive: false)
          .firstMatch(header);
      if (!_verify(auth?.group(1) ?? '', expected)) {
        client.write(
            'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="Cloud"\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
        await client.flush();
        if (active() && ++_denied >= 8) stop();
        return;
      }
      final match = RegExp(
              r'^CONNECT ([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,63}):443 HTTP/1\.[01]\r\n')
          .firstMatch(header);
      final name = match?.group(1)?.toLowerCase();
      if (name == null ||
          name.length > 253 ||
          name.endsWith('.local') ||
          name.endsWith('.lan') ||
          name.endsWith('.internal')) {
        client.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
        await client.flush();
        return;
      }
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: timeout);
      if (!active()) return;
      _peers.add(upstream);
      upstream.write('CONNECT $name:443 HTTP/1.1\r\nHost: $name:443\r\n\r\n');
      final channel = StreamIterator(upstream);
      final reply = await _header(channel).timeout(timeout);
      if (!active() || !RegExp(r'^HTTP/1\.[01] 200 ').hasMatch(reply)) return;
      client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      await client.flush();
      await Future.any([_pipe(input, upstream), _pipe(channel, client)]);
    } catch (_) {
      // Drop incomplete requests, no outbound fallback, no headers in diagnostics.
    } finally {
      _peers.remove(client);
      _peers.remove(upstream);
      upstream?.destroy();
      client.destroy();
    }
  }

  void stop() {
    ++_generation;
    _end?.cancel();
    _server?.close();
    _server = null;
    for (final socket in _peers.toList()) {
      socket.destroy();
    }
    _peers.clear();
    address.value = null;
  }
}

// Windows-only integration check. Uses only loopback and a pinned release core.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/clash/core.dart';
import 'package:fl_clash/clash/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final local = InternetAddress.loopbackIPv4;
const limit = Duration(seconds: 8);

class _Wire extends ClashHandlerInterface {
  final Socket socket;
  _Wire(this.socket) {
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final obj = jsonDecode(line) as Map<String, dynamic>;
      if (obj['id'] != '') handleResult(ActionResult.fromJson(obj));
    });
  }
  @override
  void sendMessage(String message) => socket.writeln(message);
  @override
  bool destroy() {
    socket.destroy();
    return true;
  }

  @override
  Future<bool> preload() async => true;
  @override
  void reStart() {}
}

Future<RawDatagramSocket> udpFlow(int port, int target, int tag) async {
  final source = await RawDatagramSocket.bind(local, 0);
  addTearDown(source.close);
  final response = Completer<void>();
  source.listen((event) {
    if (event != RawSocketEvent.read) return;
    final data = source.receive()?.data;
    if (data != null && data.last == tag && !response.isCompleted) {
      response.complete();
    }
  });
  // SOCKS5 IPv4 UDP header followed by a synthetic payload.
  source.send(
      [0, 0, 0, 1, 127, 0, 0, 1, target >> 8, target & 255, tag], local, port);
  await response.future.timeout(limit);
  return source;
}

void main() {
  test('release core preserves live TCP and new UDP during a network reset',
      () async {
    final binary = File(Platform.environment['CLOUD_QA_CORE']!);
    expect(Platform.isWindows, isTrue);
    expect((await sha256.bind(binary.openRead()).first).toString(),
        '14bdce311d5cf9c2f580ba552de6a538e888d40b6a1bb727bb181bc0946110a1');
    final sandbox = await Directory.current.createTemp('handover-test-');
    addTearDown(() async {
      if (sandbox.parent.absolute.path == Directory.current.absolute.path &&
          sandbox.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('handover-test-')) {
        await sandbox.delete(recursive: true);
      }
    });
    final server = await ServerSocket.bind(local, 0);
    addTearDown(server.close);
    final connected = server.first.timeout(limit);
    final process = await Process.start(
        binary.absolute.path, ['${server.port}'],
        workingDirectory: Directory.current.absolute.path);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    addTearDown(() async {
      process.kill();
      await process.exitCode.timeout(limit);
    });
    final bridge = _Wire(await connected);
    addTearDown(bridge.destroy);
    final core = ClashCore.withInterface(bridge);
    expect(
        await bridge
            .init(InitParams(homeDir: sandbox.path, version: 2026121910)),
        isTrue);
    // The mixed listener needs the same loopback port for TCP and UDP.
    Future<int> dualPort() async {
      for (var attempt = 0; attempt < 20; attempt++) {
        final reserve = await ServerSocket.bind(local, 0);
        try {
          final probe = await RawDatagramSocket.bind(local, reserve.port);
          probe.close();
          return reserve.port;
        } on SocketException {
          // A TCP ephemeral port can already be occupied by UDP.
        } finally {
          await reserve.close();
        }
      }
      throw StateError('No free TCP/UDP pair on loopback');
    }
    final port = await dualPort();
    final config = <String, dynamic>{
      'mixed-port': port,
      'allow-lan': false,
      'bind-address': '127.0.0.1',
      'mode': 'rule',
      'log-level': 'silent',
      'ipv6': false,
      'tun': {'enable': false},
      'rule': ['IP-CIDR,127.0.0.0/8,DIRECT,no-resolve', 'MATCH,REJECT'],
    };
    expect(
        await bridge
            .setupConfig(SetupParams(
                config: config,
                selectedMap: const {},
                testUrl: 'http://127.0.0.1/'))
            .timeout(limit),
        isEmpty);
    expect(await bridge.startListener(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 350));

    final tcpServer = await ServerSocket.bind(local, 0);
    addTearDown(tcpServer.close);
    tcpServer.listen((peer) {
      addTearDown(peer.destroy);
      peer.listen(peer.add);
    });
    final tcp = await Socket.connect(local, port, timeout: limit);
    addTearDown(tcp.destroy);
    final ready = Completer<void>();
    final echoed = Completer<void>();
    var incoming = '';
    tcp.listen((bytes) {
      incoming += ascii.decode(bytes);
      if (!ready.isCompleted && incoming.contains('200 ')) ready.complete();
      if (!echoed.isCompleted && incoming.endsWith('still-open')) {
        echoed.complete();
      }
    });
    final address = '127.0.0.1:${tcpServer.port}';
    tcp.write('CONNECT $address HTTP/1.1\r\nHost: $address\r\n\r\n');
    await ready.future.timeout(limit);
    tcp.write('before');
    final udp = await RawDatagramSocket.bind(local, 0);
    addTearDown(udp.close);
    udp.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = udp.receive();
      if (packet != null) udp.send(packet.data, packet.address, packet.port);
    });
    final old = await udpFlow(port, udp.port, 1);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final moved = DateTime.now();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final fresh = await udpFlow(port, udp.port, 2);
    Future<Set<String>> list() async =>
        (await core.getConnections()).map((c) => c.metadata.sourcePort).toSet();
    expect(await list(),
        containsAll(['${old.port}', '${fresh.port}', '${tcp.port}']));
    expect(await core.refreshNetwork(moved, () => true).timeout(limit), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final kept = await list();
    expect(kept, isNot(contains('${old.port}')));
    expect(kept, containsAll(['${fresh.port}', '${tcp.port}']));
    tcp.write('still-open');
    await echoed.future.timeout(limit);
    expect(await bridge.stopListener(), isTrue);
  },
      skip: !Platform.isWindows ||
          !Platform.environment.containsKey('CLOUD_QA_CORE'),
      timeout: const Timeout(Duration(seconds: 60)));
}

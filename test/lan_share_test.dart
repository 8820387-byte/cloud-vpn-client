import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/lan_share.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LAN bind rejects internet and local special addresses', () {
    for (final ip in [
      '127.0.0.1',
      '169.254.2.3',
      '203.0.113.7',
      '0.0.0.0',
      '::1'
    ]) {
      expect(LanShare.isPrivate(InternetAddress(ip)), false);
    }
    expect(LanShare.isPrivate(InternetAddress('192.168.20.1')), true);
    expect(LanShare.isPrivate(InternetAddress('172.32.20.1')), false);
  });

  test(
      'real loopback proxy requires auth, limits targets and strips auth before the core',
      () async {
    final loop = InternetAddress.loopbackIPv4;
    final proxy = await ServerSocket.bind(loop, 0);
    final share = LanShare();
    final rng = Random.secure();
    final ephemeral =
        List.generate(24, (_) => String.fromCharCode(65 + rng.nextInt(26)))
            .join();
    final seen = Completer<bool>();
    final peers = <Socket>[];
    addTearDown(() async {
      share.stop();
      for (final p in peers) {
        p.destroy();
      }
      await proxy.close();
    });
    proxy.listen((peer) {
      peers.add(peer);
      bool first = true;
      peer.listen((bytes) {
        if (first) {
          final s = ascii.decode(bytes);
          seen.complete(!s.toLowerCase().contains('authorization:') &&
              s.startsWith('CONNECT example.invalid:443 '));
          first = false;
          peer.write('HTTP/1.1 200 OK\r\n\r\n');
        } else {
          peer.add(bytes);
        }
      }, onError: (_) {});
    });
    await share.start(loop, proxy.port, ephemeral, () => true,
        loopbackTest: true);
    final port = int.parse(share.address.value!.split(':').last);
    Future<int> check(String host, bool auth) async {
      final socket = await Socket.connect(loop, port);
      peers.add(socket);
      final input = StreamIterator(socket);
      socket.write('CONNECT $host:443 HTTP/1.1\r\n');
      if (auth) {
        socket.write(
            'Proxy-Authorization: Basic ${base64.encode(utf8.encode('cloud:$ephemeral'))}\r\n');
      }
      socket.write('\r\n');
      expect(await input.moveNext().timeout(const Duration(seconds: 5)), true);
      final status = int.parse(ascii.decode(input.current).split(' ')[1]);
      if (status == 200) {
        socket.write('test');
        expect(
            await input.moveNext().timeout(const Duration(seconds: 5)), true);
        expect(ascii.decode(input.current), 'test');
      }
      socket.destroy();
      return status;
    }

    expect(await check('example.invalid', false), 407);
    expect(await check('127.0.0.1', true), 403);
    expect(await check('example.invalid', true), 200);
    expect(await seen.future, true);
    share.stop();
    expect(share.address.value, isNull);
    await expectLater(
        Socket.connect(loop, port), throwsA(isA<SocketException>()));
  });
}

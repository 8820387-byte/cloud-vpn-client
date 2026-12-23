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

  test('Wi-Fi share supports passwordless all-port HTTP/CONNECT and blocks SSRF',
      () async {
    final loop = InternetAddress.loopbackIPv4;
    final upstream = await ServerSocket.bind(loop, 0);
    final share = LanShare();
    final peers = <Socket>[];
    final receivedLines = <String>[];
    addTearDown(() async {
      share.stop();
      for (final p in peers) {
        p.destroy();
      }
      await upstream.close();
    });
    upstream.listen((peer) {
      peers.add(peer);
      peer.listen((bytes) {
        final text = latin1.decode(bytes);
        final first = text.split('\r\n').first;
        receivedLines.add(first);
        if (first.startsWith('CONNECT ')) {
          peer.write('HTTP/1.1 200 Connection Established\r\n\r\n');
        } else if (first.startsWith('GET http://')) {
          expect(text.toLowerCase().contains('proxy-authorization:'), false);
          peer.write('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK');
        }
      }, onError: (_) {});
    });

    await share.start(
      loop,
      upstream.port,
      '',
      () => true,
      loopbackTest: true,
      requireAuth: false,
      allowAllPorts: true,
      autoExpire: false,
      duration: null,
    );
    expect(share.session.value?.hasAuth, false);
    expect(share.session.value?.expiresAt, isNull);
    final port = share.session.value!.port;

    Future<String> sendRaw(String req) async {
      final s = await Socket.connect(loop, port);
      peers.add(s);
      final it = StreamIterator(s);
      s.write(req);
      expect(await it.moveNext().timeout(const Duration(seconds: 5)), true);
      final resp = latin1.decode(it.current);
      s.destroy();
      return resp;
    }

    // 任意端口 CONNECT 成功
    expect(await sendRaw('CONNECT example.com:8443 HTTP/1.1\r\n\r\n'),
        startsWith('HTTP/1.1 200 '));
    // SSRF 内网 / 本地域名一律拦截
    expect(await sendRaw('CONNECT 192.168.1.1:80 HTTP/1.1\r\n\r\n'),
        startsWith('HTTP/1.1 403 '));
    expect(await sendRaw('CONNECT nas.local:443 HTTP/1.1\r\n\r\n'),
        startsWith('HTTP/1.1 403 '));
    // 明文 HTTP 代理成功且不透传 Proxy-Authorization
    expect(
      await sendRaw(
          'GET http://example.com/test HTTP/1.1\r\nHost: example.com\r\nProxy-Authorization: Basic secret\r\n\r\n'),
      contains('200 OK'),
    );
    expect(receivedLines, contains('CONNECT example.com:8443 HTTP/1.1'));
    expect(receivedLines, contains('GET http://example.com/test HTTP/1.1'));
  });

  test('Wi-Fi share supports SOCKS5 auth with yuelian user and blocks loopback',
      () async {
    final loop = InternetAddress.loopbackIPv4;
    final upstream = await ServerSocket.bind(loop, 0);
    final share = LanShare();
    final peers = <Socket>[];
    addTearDown(() async {
      share.stop();
      for (final p in peers) {
        p.destroy();
      }
      await upstream.close();
    });
    upstream.listen((peer) {
      peers.add(peer);
      var stage = 0;
      peer.listen((bytes) {
        if (stage == 0) {
          stage = 1;
          peer.add([0x05, 0x00]); // no auth accepted
        } else if (stage == 1) {
          stage = 2;
          peer.add([0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        } else {
          peer.add(bytes);
        }
      }, onError: (_) {});
    });

    final pin = LanShare.generatePin();
    expect(pin.length, 6);
    await share.start(
      loop,
      upstream.port,
      pin,
      () => true,
      loopbackTest: true,
      requireAuth: true,
      allowAllPorts: true,
    );
    final port = share.session.value!.port;

    // 1. 错误密码被拒绝 (0x01 0x01)
    final bad = await Socket.connect(loop, port);
    peers.add(bad);
    final badIt = StreamIterator(bad);
    bad.add([0x05, 0x01, 0x02]);
    expect(await badIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(badIt.current, [0x05, 0x02]);
    bad.add([0x01, 7, ...utf8.encode('yuelian'), 5, ...utf8.encode('wrong')]);
    expect(await badIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(badIt.current, [0x01, 0x01]);
    bad.destroy();

    // 2. 正确 yuelian 密码 + 访问 127.0.0.1 被拦截 (REP=0x02)
    final blocked = await Socket.connect(loop, port);
    peers.add(blocked);
    final blkIt = StreamIterator(blocked);
    blocked.add([0x05, 0x01, 0x02]);
    await blkIt.moveNext();
    blocked.add([0x01, 7, ...utf8.encode('yuelian'), pin.length, ...utf8.encode(pin)]);
    expect(await blkIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(blkIt.current, [0x01, 0x00]);
    blocked.add([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x00, 0x50]);
    expect(await blkIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(blkIt.current[1], 0x02);
    blocked.destroy();

    // 3. 正确密码 + 公网域名转发成功并双向回显
    final ok = await Socket.connect(loop, port);
    peers.add(ok);
    final okIt = StreamIterator(ok);
    ok.add([0x05, 0x01, 0x02]);
    await okIt.moveNext();
    ok.add([0x01, 7, ...utf8.encode('yuelian'), pin.length, ...utf8.encode(pin)]);
    await okIt.moveNext();
    final domain = utf8.encode('example.com');
    ok.add([0x05, 0x01, 0x00, 0x03, domain.length, ...domain, 0x01, 0xBB]);
    expect(await okIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(okIt.current[1], 0x00);
    ok.add(utf8.encode('ping'));
    expect(await okIt.moveNext().timeout(const Duration(seconds: 5)), true);
    expect(utf8.decode(okIt.current), 'ping');
    ok.destroy();
  });
}

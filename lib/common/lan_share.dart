import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

class LanNetwork {
  final String name;
  final String address;
  final String kind;
  final int priority;

  const LanNetwork({
    required this.name,
    required this.address,
    required this.kind,
    required this.priority,
  });

  String get displayLabel => '$kind · $address';
}

class LanShareSession {
  final String host;
  final int port;
  final String? username;
  final String? password;
  final DateTime startedAt;
  final DateTime? expiresAt;
  final bool allowAllPorts;

  const LanShareSession({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    required this.startedAt,
    required this.expiresAt,
    required this.allowAllPorts,
  });

  String get address => '$host:$port';
  bool get hasAuth => password != null && password!.isNotEmpty;

  String get httpProxyUrl =>
      hasAuth ? 'http://$username:$password@$host:$port' : 'http://$host:$port';

  String get socksProxyUrl => hasAuth
      ? 'socks5://$username:$password@$host:$port'
      : 'socks5://$host:$port';
}

/// 局域网 Wi-Fi / 热点代理中继：
/// - 始终将目标连接转发到本机 Mihomo mixed-port；
/// - 限制仅同网段（/24）私网设备可接入，并拦截回环/私网/本地域名防 SSRF；
/// - 支持 HTTP CONNECT、普通 HTTP 代理与 SOCKS5 协议，绝不把认证头透传给上游。
class LanShare {
  static final instance = LanShare();
  static const defaultUsername = 'yuelian';
  static const legacyUsername = 'cloud';

  final address = ValueNotifier<String?>(null);
  final session = ValueNotifier<LanShareSession?>(null);
  final activePeers = ValueNotifier<int>(0);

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

  static bool _isBlockedTargetHost(String host) {
    final lower = host.toLowerCase();
    if (lower.isEmpty ||
        lower.length > 253 ||
        lower == 'localhost' ||
        lower.endsWith('.local') ||
        lower.endsWith('.lan') ||
        lower.endsWith('.internal')) {
      return true;
    }
    final parsed = InternetAddress.tryParse(lower);
    if (parsed != null) {
      if (parsed.isLoopback || parsed.isMulticast || parsed.isLinkLocal) {
        return true;
      }
      if (parsed.type == InternetAddressType.IPv4) {
        final b = parsed.rawAddress;
        if (b[0] == 0 ||
            b[0] == 127 ||
            b[0] == 10 ||
            (b[0] == 100 && b[1] >= 64 && b[1] < 128) ||
            (b[0] == 169 && b[1] == 254) ||
            (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
            (b[0] == 192 && b[1] == 168)) {
          return true;
        }
      } else {
        // IPv6 回环、链路本地、唯一本地地址一律拦截
        final b = parsed.rawAddress;
        if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true;
        if ((b[0] & 0xfe) == 0xfc) return true;
      }
    }
    return false;
  }

  static (String, int) _classifyInterface(String name, String ip) {
    final lower = name.toLowerCase();
    if (ip.startsWith('192.168.43.') ||
        ip.startsWith('192.168.137.') ||
        ip.startsWith('172.20.10.') ||
        RegExp(r'ap\d|softap|hotspot|bridge100|local area connection\*')
            .hasMatch(lower)) {
      return ('热点 / 共享网络', 0);
    }
    if (RegExp(r'wi-?fi|wlan|en0|wlp|wlx|无线').hasMatch(lower)) {
      return ('Wi-Fi', 1);
    }
    if (RegExp(r'eth|en\d|enp|eno|以太网|ethernet').hasMatch(lower)) {
      return ('有线局域网', 2);
    }
    return ('局域网 ($name)', 3);
  }

  static Future<List<LanNetwork>> networkEntries() async {
    final seen = <String>{};
    final result = <LanNetwork>[];
    for (final link in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    )) {
      if (RegExp('tun|utun|wintun|virtual|vmware|docker|veth|hyper-v|tailscale|wireguard',
              caseSensitive: false)
          .hasMatch(link.name)) {
        continue;
      }
      for (final ip in link.addresses) {
        if (!isPrivate(ip) || !seen.add(ip.address)) continue;
        final (kind, priority) = _classifyInterface(link.name, ip.address);
        result.add(LanNetwork(
          name: link.name,
          address: ip.address,
          kind: kind,
          priority: priority,
        ));
      }
    }
    result.sort((a, b) {
      final byPriority = a.priority.compareTo(b.priority);
      return byPriority != 0 ? byPriority : a.address.compareTo(b.address);
    });
    return result;
  }

  static Future<List<String>> networks() async => [
        for (final entry in await networkEntries()) entry.address,
      ];

  /// 生成 6 位易读随机密码（避开易混淆字符 0/O/1/I/l）
  static String generatePin({int length = 6}) {
    const alphabet = '23456789abcdefghjkmnpqrstuvwxyz';
    final rng = Random.secure();
    return List.generate(length, (_) => alphabet[rng.nextInt(alphabet.length)])
        .join();
  }

  /// 启动局域网共享。
  /// - 保留原位置参数签名以完全兼容既有调用与单测；
  /// - 传 `password = ''` 且 `requireAuth = false` 时开启家庭 Wi-Fi 免密模式；
  /// - 传 `allowAllPorts = true` 时支持 HTTP / HTTPS 全端口及 SOCKS5；
  /// - 传 `duration = null` 且 `autoExpire = false` 时随 VPN 连接一直有效。
  Future<void> start(
    InternetAddress local,
    int mixedPort,
    String password,
    bool Function() connected, {
    bool loopbackTest = false,
    bool requireAuth = true,
    bool allowAllPorts = false,
    Duration? duration = const Duration(minutes: 30),
    bool autoExpire = true,
  }) async {
    final trimmedPassword = password.trim();
    final minLen = allowAllPorts ? 4 : 12;
    final authEnabled = requireAuth || trimmedPassword.isNotEmpty;
    if ((!loopbackTest && !(await networks()).contains(local.address)) ||
        _server != null ||
        !connected() ||
        mixedPort <= 0 ||
        mixedPort > 65535 ||
        !(isPrivate(local) || loopbackTest && local.isLoopback) ||
        (authEnabled &&
            !RegExp('^[!-~]{$minLen,64}\$').hasMatch(trimmedPassword))) {
      throw StateError('unavailable');
    }
    final gen = ++_generation;
    final expectedDigests = authEnabled
        ? <List<int>>[
            sha256
                .convert(utf8.encode('$defaultUsername:$trimmedPassword'))
                .bytes,
            sha256
                .convert(utf8.encode('$legacyUsername:$trimmedPassword'))
                .bytes,
          ]
        : null;
    final server = await ServerSocket.bind(local, 0, backlog: 16);
    if (!connected() || gen != _generation) {
      await server.close();
      throw StateError('changed');
    }
    _server = server;
    var lastCheck = 0;
    bool checking = false;
    Future<void> checkInterface() async {
      if (loopbackTest || checking || gen != _generation) return;
      checking = true;
      try {
        final available = await networks().timeout(const Duration(seconds: 3));
        if (gen == _generation && !available.contains(local.address)) {
          stop();
        }
      } catch (_) {
        if (gen == _generation) stop();
      } finally {
        checking = false;
      }
    }

    _denied = 0;
    final subnet =
        local.address.substring(0, local.address.lastIndexOf('.') + 1);
    bool active() => gen == _generation && connected();
    server.listen((client) {
      if (!active() ||
          _peers.length >= 48 ||
          !client.remoteAddress.address.startsWith(subnet)) {
        client.destroy();
        return;
      }
      _peers.add(client);
      _syncPeerCount();
      unawaited(_handle(
        client,
        mixedPort,
        expectedDigests,
        authEnabled ? trimmedPassword : null,
        allowAllPorts,
        active,
      ));
    }, onError: (_) {
      if (gen == _generation) stop();
    });
    final now = DateTime.now();
    final deadline = (autoExpire && duration != null) ? now.add(duration) : null;
    address.value = '${local.address}:${server.port}';
    session.value = LanShareSession(
      host: local.address,
      port: server.port,
      username: authEnabled ? defaultUsername : null,
      password: authEnabled ? trimmedPassword : null,
      startedAt: now,
      expiresAt: deadline,
      allowAllPorts: allowAllPorts,
    );
    _end = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!active() || (deadline != null && DateTime.now().isAfter(deadline))) {
        stop();
        return;
      }
      if (++lastCheck >= 5) {
        lastCheck = 0;
        unawaited(checkInterface());
      }
    });
  }

  void _syncPeerCount() {
    // 每条活跃转发包含客户端 + 上游 2 条 socket
    activePeers.value = (_peers.length + 1) ~/ 2;
  }

  Future<Uint8List?> _peekFirstChunk(_BufferedReader reader) async {
    return reader.readSome();
  }

  Future<String> _readHttpHeader(_BufferedReader reader) async {
    final buf = BytesBuilder(copy: false);
    while (true) {
      final chunk = await reader.readSome();
      if (chunk == null) break;
      buf.add(chunk);
      final bytes = buf.toBytes();
      final idx = _findHeaderEnd(bytes);
      if (idx != -1) {
        final headerEnd = idx + 4;
        if (bytes.length > headerEnd) {
          reader.unread(Uint8List.sublistView(bytes, headerEnd));
        }
        return latin1.decode(Uint8List.sublistView(bytes, 0, headerEnd));
      }
      if (bytes.length > 16384) break;
    }
    throw const FormatException('invalid');
  }

  static int _findHeaderEnd(Uint8List bytes) {
    for (int i = 0; i <= bytes.length - 4; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  static bool _ctEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; ++i) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static bool _verifyBasic(String auth, List<List<int>> expectedList) {
    if (!auth.startsWith('Basic ')) return false;
    try {
      final provided = sha256.convert(base64.decode(auth.substring(6))).bytes;
      for (final expected in expectedList) {
        if (_ctEquals(provided, expected)) return true;
      }
      return false;
    } on FormatException {
      return false;
    }
  }

  static bool _verifyUserPass(
    String user,
    String pass,
    String expectedPassword,
  ) {
    if (user != defaultUsername && user != legacyUsername) return false;
    final a = sha256.convert(utf8.encode(pass)).bytes;
    final b = sha256.convert(utf8.encode(expectedPassword)).bytes;
    return _ctEquals(a, b);
  }

  Future<void> _pipeReader(_BufferedReader src, Socket dest) async {
    while (true) {
      final chunk = await src.readSome();
      if (chunk == null) break;
      dest.add(chunk);
      await dest.flush();
    }
  }

  Future<void> _pipeStream(StreamIterator<Uint8List> src, Socket dest) async {
    while (await src.moveNext()) {
      dest.add(src.current);
      await dest.flush();
    }
  }

  Future<void> _handle(
    Socket client,
    int mixedPort,
    List<List<int>>? expectedDigests,
    String? expectedPassword,
    bool allowAllPorts,
    bool Function() active,
  ) async {
    Socket? upstream;
    final reader = _BufferedReader(StreamIterator(client));
    const timeout = Duration(seconds: 8);
    try {
      final first = await _peekFirstChunk(reader).timeout(timeout);
      if (first == null || first.isEmpty || !active()) return;
      reader.unread(first);

      // SOCKS5 协议支持（仅在全端口模式启用，首字节 0x05）
      if (allowAllPorts && first[0] == 0x05) {
        upstream = await _handleSocks5(
          client,
          reader,
          mixedPort,
          expectedPassword,
          active,
          timeout,
        );
        return;
      }

      // HTTP / HTTPS CONNECT 代理处理
      final header = await _readHttpHeader(reader).timeout(timeout);
      if (!active()) return;

      if (expectedDigests != null) {
        final auth = RegExp(r'^Proxy-Authorization: *([^\r\n]+)',
                multiLine: true, caseSensitive: false)
            .firstMatch(header);
        if (!_verifyBasic(auth?.group(1) ?? '', expectedDigests)) {
          client.write(
              'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="YueLian VPN"\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
          await client.flush();
          if (active() && ++_denied >= 8) stop();
          return;
        }
      }

      final firstLine = header.split('\r\n').first;
      if (firstLine.startsWith('CONNECT ')) {
        final match = RegExp(
                r'^CONNECT ([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.[a-zA-Z]{2,63}|\d{1,3}(?:\.\d{1,3}){3}):(\d{1,5}) HTTP/1\.[01]$')
            .firstMatch(firstLine);
        final host = match?.group(1)?.toLowerCase();
        final targetPort = int.tryParse(match?.group(2) ?? '') ?? 0;
        final portAllowed = allowAllPorts
            ? (targetPort >= 1 && targetPort <= 65535)
            : targetPort == 443;
        final hostAllowed = host != null &&
            !_isBlockedTargetHost(host) &&
            (allowAllPorts || InternetAddress.tryParse(host) == null);
        if (!portAllowed || !hostAllowed) {
          client.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
          await client.flush();
          return;
        }
        upstream = await Socket.connect(InternetAddress.loopbackIPv4, mixedPort,
            timeout: timeout);
        if (!active()) return;
        _peers.add(upstream);
        _syncPeerCount();
        upstream.write(
            'CONNECT $host:$targetPort HTTP/1.1\r\nHost: $host:$targetPort\r\n\r\n');
        final upReader = _BufferedReader(StreamIterator(upstream));
        final reply = await _readHttpHeader(upReader).timeout(timeout);
        if (!active() || !RegExp(r'^HTTP/1\.[01] 200 ').hasMatch(reply)) return;
        client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
        await client.flush();
        await Future.any([
          _pipeReader(reader, upstream),
          _pipeReader(upReader, client),
        ]);
        return;
      }

      // 普通明文 HTTP 代理请求（仅全端口模式允许）
      if (!allowAllPorts) {
        client.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
        await client.flush();
        return;
      }
      final reqMatch =
          RegExp(r'^([A-Z]+) (http://[^\s]+) (HTTP/1\.[01])$').firstMatch(firstLine);
      if (reqMatch == null) {
        client.write('HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n');
        await client.flush();
        return;
      }
      final uri = Uri.tryParse(reqMatch.group(2)!);
      if (uri == null || uri.host.isEmpty || _isBlockedTargetHost(uri.host)) {
        client.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
        await client.flush();
        return;
      }
      // 剥离代理认证头，避免凭据泄露给上游或目标站
      final lines = header.split('\r\n');
      final cleaned = <String>[lines.first];
      for (int i = 1; i < lines.length; i++) {
        final line = lines[i];
        if (line.isEmpty) continue;
        final lower = line.toLowerCase();
        if (lower.startsWith('proxy-authorization:') ||
            lower.startsWith('proxy-connection:')) {
          continue;
        }
        cleaned.add(line);
      }
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, mixedPort,
          timeout: timeout);
      if (!active()) return;
      _peers.add(upstream);
      _syncPeerCount();
      upstream.write('${cleaned.join('\r\n')}\r\nConnection: close\r\n\r\n');
      await upstream.flush();
      await Future.any([
        _pipeReader(reader, upstream),
        _pipeStream(StreamIterator(upstream), client),
      ]);
    } catch (_) {
      // 丢弃异常连接，不回退直连，不在诊断日志中记录任何凭据或请求头。
    } finally {
      _peers.remove(client);
      if (upstream != null) _peers.remove(upstream);
      _syncPeerCount();
      upstream?.destroy();
      client.destroy();
    }
  }

  Future<Socket?> _handleSocks5(
    Socket client,
    _BufferedReader reader,
    int mixedPort,
    String? expectedPassword,
    bool Function() active,
    Duration timeout,
  ) async {
    final hdr = await reader.readExact(2).timeout(timeout);
    if (hdr[0] != 0x05) return null;
    final nMethods = hdr[1];
    final methods = await reader.readExact(nMethods).timeout(timeout);
    if (!active()) return null;

    if (expectedPassword != null) {
      if (!methods.contains(0x02)) {
        client.add(Uint8List.fromList([0x05, 0xFF]));
        await client.flush();
        return null;
      }
      client.add(Uint8List.fromList([0x05, 0x02]));
      await client.flush();
      final authVer = await reader.readExact(2).timeout(timeout);
      if (authVer[0] != 0x01) return null;
      final uLen = authVer[1];
      final user = utf8.decode(await reader.readExact(uLen).timeout(timeout),
          allowMalformed: true);
      final pLen = (await reader.readExact(1).timeout(timeout))[0];
      final pass = utf8.decode(await reader.readExact(pLen).timeout(timeout),
          allowMalformed: true);
      if (!_verifyUserPass(user, pass, expectedPassword)) {
        client.add(Uint8List.fromList([0x01, 0x01]));
        await client.flush();
        if (active() && ++_denied >= 8) stop();
        return null;
      }
      client.add(Uint8List.fromList([0x01, 0x00]));
      await client.flush();
    } else {
      if (!methods.contains(0x00)) {
        client.add(Uint8List.fromList([0x05, 0xFF]));
        await client.flush();
        return null;
      }
      client.add(Uint8List.fromList([0x05, 0x00]));
      await client.flush();
    }

    // 读取 SOCKS5 请求头: VER CMD RSV ATYP
    final reqHead = await reader.readExact(4).timeout(timeout);
    if (reqHead[0] != 0x05 || reqHead[1] != 0x01) {
      // 仅支持 TCP CONNECT
      client.add(Uint8List.fromList([0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]));
      await client.flush();
      return null;
    }
    final atyp = reqHead[3];
    final rawAddr = BytesBuilder(copy: false)..add(reqHead);
    String targetHost;
    if (atyp == 0x01) {
      final ipBytes = await reader.readExact(4).timeout(timeout);
      rawAddr.add(ipBytes);
      targetHost = InternetAddress.fromRawAddress(ipBytes).address;
    } else if (atyp == 0x03) {
      final dLen = (await reader.readExact(1).timeout(timeout))[0];
      final domainBytes = await reader.readExact(dLen).timeout(timeout);
      rawAddr.addByte(dLen);
      rawAddr.add(domainBytes);
      targetHost = utf8.decode(domainBytes, allowMalformed: false);
    } else if (atyp == 0x04) {
      final ipBytes = await reader.readExact(16).timeout(timeout);
      rawAddr.add(ipBytes);
      targetHost = InternetAddress.fromRawAddress(ipBytes).address;
    } else {
      client.add(Uint8List.fromList([0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0]));
      await client.flush();
      return null;
    }
    final portBytes = await reader.readExact(2).timeout(timeout);
    rawAddr.add(portBytes);
    final targetPort = (portBytes[0] << 8) | portBytes[1];
    if (targetPort <= 0 || _isBlockedTargetHost(targetHost)) {
      client.add(Uint8List.fromList([0x05, 0x02, 0x00, 0x01, 0, 0, 0, 0, 0, 0]));
      await client.flush();
      return null;
    }

    // 转发给本机 Mihomo mixed-port（无认证 SOCKS5 握手）
    final upstream = await Socket.connect(
        InternetAddress.loopbackIPv4, mixedPort,
        timeout: timeout);
    if (!active()) {
      upstream.destroy();
      return null;
    }
    _peers.add(upstream);
    _syncPeerCount();
    final upReader = _BufferedReader(StreamIterator(upstream));
    upstream.add(Uint8List.fromList([0x05, 0x01, 0x00]));
    await upstream.flush();
    final upMethod = await upReader.readExact(2).timeout(timeout);
    if (upMethod[0] != 0x05 || upMethod[1] != 0x00) {
      return upstream;
    }
    upstream.add(rawAddr.toBytes());
    await upstream.flush();

    // 原样转发上游 SOCKS5 响应与后续双向字节流
    await Future.any([
      _pipeReader(reader, upstream),
      _pipeReader(upReader, client),
    ]);
    return upstream;
  }

  void stop() {
    ++_generation;
    _end?.cancel();
    _end = null;
    _server?.close();
    _server = null;
    for (final socket in _peers.toList()) {
      socket.destroy();
    }
    _peers.clear();
    activePeers.value = 0;
    address.value = null;
    session.value = null;
  }
}

class _BufferedReader {
  final StreamIterator<Uint8List> _iter;
  final List<Uint8List> _pending = [];

  _BufferedReader(this._iter);

  void unread(Uint8List data) {
    if (data.isNotEmpty) {
      _pending.insert(0, data);
    }
  }

  Future<Uint8List?> readSome() async {
    if (_pending.isNotEmpty) {
      return _pending.removeAt(0);
    }
    if (await _iter.moveNext()) {
      return _iter.current;
    }
    return null;
  }

  Future<Uint8List> readExact(int count) async {
    final out = Uint8List(count);
    var offset = 0;
    while (offset < count) {
      final chunk = await readSome();
      if (chunk == null) {
        throw const FormatException('unexpected eof');
      }
      final take = min(count - offset, chunk.length);
      out.setRange(offset, offset + take, chunk);
      offset += take;
      if (take < chunk.length) {
        unread(Uint8List.sublistView(chunk, take));
      }
    }
    return out;
  }
}

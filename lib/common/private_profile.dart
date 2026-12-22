import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const privateProfileEnabled =
    bool.fromEnvironment('CLOUD_PRIVATE_PROFILE', defaultValue: true);
const _primary = 'cloud.ihezu.me';
// A second origin is a build-time trust decision, never taken from a subscription.
const _gateway = 'api.lmtcloud.xyz';
const _standby = 'api2.lmtcloud.xyz:8443';
const _limit = 16 * 1024 * 1024;

class ProfileUnavailable implements Exception {
  final bool canRetry;
  const ProfileUnavailable({this.canRetry = false});
  @override
  String toString() => canRetry ? '订阅服务暂时不可用，已保留原配置。' : '订阅校验失败，请检查登录状态和套餐有效期。';
}

class ProfilePayload {
  final Uint8List data;
  final String usage;
  const ProfilePayload(this.data, this.usage);
}

String? profileCredential(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != _primary ||
      uri.port != 443 ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final query = uri.queryParametersAll;
  if (query.keys.any((k) => !['flag', 'token'].contains(k)) ||
      query.values.any((v) => v.length != 1) ||
      (query['flag'] != null &&
          !['flclash', 'clashmeta', 'mihomo']
              .contains(query['flag']!.single))) {
    return null;
  }
  final value = uri.path == '/api/v1/client/subscribe'
      ? query['token']?.single
      : (uri.path.startsWith('/s/') && !query.containsKey('token')
          ? uri.path.substring(3)
          : null);
  if (value == null ||
      value.startsWith('one6-') ||
      !RegExp(r'^[a-zA-Z0-9_-]{16,128}$').hasMatch(value)) {
    return null;
  }
  return value;
}

List<String> profileHosts([String mirror = _standby]) =>
    [_gateway, if (mirror == _standby) _standby];

Future<ProfilePayload> tryProfileHosts(
    List<String> hosts, Future<ProfilePayload> Function(String) get) async {
  for (final host in hosts) {
    try {
      return await get(host);
    } on ProfileUnavailable catch (e) {
      if (!e.canRetry) {
        rethrow;
      }
    }
  }
  throw const ProfileUnavailable(canRetry: true);
}

Future<ProfilePayload> fetchPrivateProfile(String credential) =>
    tryProfileHosts(profileHosts(), (host) async {
      final client = HttpClient()
        ..badCertificateCallback = null
        ..connectionTimeout = const Duration(seconds: 5);
      try {
        return await postPrivateProfile(
                client, Uri.https(host, '/nft/api/v1/profile'), credential)
            .timeout(const Duration(seconds: 12));
      } on TlsException {
        throw const ProfileUnavailable();
      } on TimeoutException {
        throw const ProfileUnavailable(canRetry: true);
      } on SocketException {
        throw const ProfileUnavailable(canRetry: true);
      } on HttpException {
        throw const ProfileUnavailable();
      } finally {
        client.close(force: true);
      }
    });

Future<ProfilePayload> postPrivateProfile(
    HttpClient client, Uri url, String credential) async {
  if (url.scheme != 'https' ||
      url.hasQuery ||
      url.hasFragment ||
      url.userInfo.isNotEmpty ||
      url.path != '/nft/api/v1/profile') {
    throw const ProfileUnavailable();
  }
  final req = await client.postUrl(url);
  req.followRedirects = false;
  req.contentLength = 0;
  req.headers.set('X-Cloud-Transports', 'xhttp-v1');
  req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $credential');
  req.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  final response = await req.close();
  if (response.statusCode != 200) {
    throw ProfileUnavailable(
        canRetry: [502, 503, 504].contains(response.statusCode));
  }
  final usage = response.headers.value('subscription-userinfo');
  if (usage == null ||
      response.headers.contentType?.mimeType != 'application/octet-stream' ||
      response.contentLength <= 0 ||
      response.contentLength > _limit) {
    throw const ProfileUnavailable();
  }
  final fields = <String, int>{};
  for (final pair in usage.split(';')) {
    final m = RegExp(r'^(upload|download|total|expire)=([0-9]{1,19})$')
        .firstMatch(pair.trim());
    if (m == null || fields.containsKey(m[1])) {
      throw const ProfileUnavailable();
    }
    fields[m[1]!] = int.tryParse(m[2]!) ?? (throw const ProfileUnavailable());
  }
  final expiry = fields['expire'] ?? 0;
  // total == 0 表示不限流量套餐，仅在 total > 0 时检查流量配额，与服务端 profile_api.py 对齐
  if (!fields.keys.toSet().containsAll(['total', 'upload', 'download']) ||
      (fields['total']! > 0 &&
          fields['total']! - fields['upload']! <= fields['download']!) ||
      (expiry > 0 && expiry <= DateTime.now().millisecondsSinceEpoch ~/ 1000)) {
    throw const ProfileUnavailable();
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _limit) {
      throw const ProfileUnavailable();
    }
    bytes.add(chunk);
  }
  if (bytes.length != response.contentLength) {
    throw const ProfileUnavailable();
  }
  return ProfilePayload(bytes.takeBytes(), usage);
}

// Stage on the same volume. Never truncate the last validated subscription.
Future<bool> replaceProfile(
    File destination, Uint8List bytes, bool Function()? canWrite) async {
  if (bytes.isEmpty) {
    throw const ProfileUnavailable();
  }
  if (canWrite?.call() == false) {
    return false;
  }
  await destination.parent.create(recursive: true);
  final rand = Random.secure();
  final tmp = File(
      '${destination.path}.${rand.nextInt(1 << 31)}-${rand.nextInt(1 << 31)}.tmp');
  await tmp.create(exclusive: true);
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    if (canWrite?.call() == false) {
      return false;
    }
    tmp.renameSync(destination.path);
    return true;
  } finally {
    if (tmp.existsSync()) {
      tmp.deleteSync();
    }
  }
}

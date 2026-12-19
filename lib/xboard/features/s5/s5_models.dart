import 's5_guard.dart';

// The catalogue and multipliers mirror the Cloud dashboard and buy service.
// Keep the full order keys for the regions with randomly assigned cities.
const regionPrices = <String, int>{
  '美国 · 随机城市': 35,
  '日本 · 随机城市': 62,
  '韩国': 62,
  '新加坡': 62,
  '台湾': 62,
  '香港': 62,
};
const s5Tiers = {1: '10M', 2: '20–200M'};
const s5Durations = [1, 3, 12];

class S5Order {
  final int? id;
  final S5Guard? guard;
  final String title, state, bandwidth, exitIp;
  final DateTime? expires;
  final String? _host, _user, _pass;
  final int? _port;
  S5Order._(this.title, this.state, this.bandwidth, this.exitIp, this.expires,
      this._host, this._port, this._user, this._pass, this.id, this.guard);

  factory S5Order.fromJson(Map row) {
    final meta = row['s5_info'];
    final s = row['s5'];
    final seconds = int.tryParse('${row['expires']}');
    final expiry = seconds != null && seconds > 0 && seconds < 100000000000
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
        : null;
    final state = row['state']?.toString() ?? '未知状态';
    final owned = state == '已开通' &&
        (expiry == null || expiry.isAfter(DateTime.now())) &&
        (seconds == 0 || expiry != null || row['expires'] == null) &&
        meta is Map &&
        meta['shared'] == false &&
        s is Map;
    final id = row['id'];
    // Legacy orders may have an authenticated guard but no direct credentials.
    // Never infer credential ownership from the acceleration metadata.
    final snapshot = row['s5_guard'];
    final registered = meta is Map ? meta['exit_ip'] : null;
    final exitIp = registered is String && registered.isNotEmpty
        ? registered
        : snapshot is Map && snapshot['exit_ip'] is String
            ? snapshot['exit_ip'] as String
            : '';
    return S5Order._(
        (row['region'] ?? row['label'] ?? row['kind'] ?? '独享住宅 IP').toString(),
        state,
        row['bandwidth']?.toString() ?? '',
        exitIp,
        expiry,
        owned ? s['host']?.toString() : null,
        owned ? int.tryParse('${s['port']}') : null,
        owned ? s['username']?.toString() : null,
        owned ? s['password']?.toString() : null,
        id is int && id > 0 ? id : null,
        snapshot == null || (meta is Map && meta['shared'] == true)
            ? null
            : S5Guard.parse(snapshot, exitIp));
  }

  bool get expired => state.trim() == '已到期' || state.trim() == '已过期' ||
      (expires != null && !expires!.isAfter(DateTime.now()));
  bool get active => state == '已开通' && !expired;
  bool get canAccelerate =>
      id != null &&
      expires != null &&
      active &&
      guard?.verifiedAt(DateTime.now()) == true &&
      guard!.entries.length >= 2;
  bool matchesRefresh(S5Order fresh) =>
      canAccelerate &&
      fresh.canAccelerate &&
      fresh.id == id &&
      fresh.exitIp == exitIp &&
      guard!.entries.length == fresh.guard!.entries.length &&
      guard!.entries.keys.every(fresh.guard!.entries.containsKey);
  bool get canCopy =>
      active &&
      _host != null &&
      _host!.trim().isNotEmpty &&
      !RegExp(r'[\s/@?#]').hasMatch(_host!) &&
      _port != null &&
      _port! > 0 &&
      _port! <= 65535;
  String? get address =>
      canCopy ? '${_host!.contains(':') ? '[$_host]' : _host}:$_port' : null;
  String? connection({required bool uri}) {
    if (!canCopy) return null;
    final user = _user ?? '';
    final pass = _pass ?? '';
    final auth = user.isNotEmpty || pass.isNotEmpty;
    if (!uri) return auth ? '$address:$user:$pass' : address;
    final creds = auth
        ? '${Uri.encodeComponent(user)}:${Uri.encodeComponent(pass)}@'
        : '';
    return 'socks5://$creds$address';
  }
}

bool paymentComplete(String? state) => state == 'ready' || state == 'claimed';

// The catalogue and multipliers mirror the Cloud dashboard and buy service.
// Only the amount returned for the actual order is payable.
const regionPrices = <String, int>{
  '美国 · 随机城市': 35,
  '香港': 62,
  '日本 · 随机城市': 62,
  '台湾': 62,
  '新加坡': 62,
  '韩国': 62,
  '英国': 62,
  '德国': 62,
  '法国': 62,
  '荷兰': 62,
  '加拿大': 62,
  '澳大利亚': 62,
  '意大利': 62,
  '西班牙': 62,
  '波兰': 62,
  '巴西': 62,
  '罗马尼亚': 62,
  '马来西亚': 62,
  '菲律宾': 62,
  '印尼': 62,
  '阿联酋': 62,
  '越南': 62,
  '奥地利': 35,
  '瑞士': 35,
  '保加利亚': 35,
  '丹麦': 35,
  '挪威': 35,
  '匈牙利': 35,
  '比利时': 35,
  '印度': 35,
  '土耳其': 35,
  '乌克兰': 35,
  '以色列': 35,
  '拉脱维亚': 35,
  '秘鲁': 35,
  '瑞典': 35,
  '孟加拉': 35,
  '尼日利亚': 35,
  '洪都拉斯': 35,
  '捷克': 35,
  '克罗地亚': 35,
  '葡萄牙': 35,
  '希腊': 35,
  '芬兰': 35,
  '哥伦比亚': 35,
  '爱尔兰': 35,
  '泰国': 35,
  '智利': 35,
  '墨西哥': 35,
  '斯洛伐克': 35,
  '立陶宛': 35,
};
const s5Tiers = {1: '10M', 2: '50M', 3: '100–200M'};
const s5Durations = [1, 3, 12];

class S5Order {
  final String title, state, bandwidth, exitIp;
  final DateTime? expires;
  final String? _host, _user, _pass;
  final int? _port;
  S5Order._(this.title, this.state, this.bandwidth, this.exitIp, this.expires,
      this._host, this._port, this._user, this._pass);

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
    return S5Order._(
        (row['region'] ?? row['label'] ?? row['kind'] ?? '独享住宅 IP').toString(),
        state,
        row['bandwidth']?.toString() ?? '',
        meta is Map ? meta['exit_ip']?.toString() ?? '' : '',
        expiry,
        owned ? s['host']?.toString() : null,
        owned ? int.tryParse('${s['port']}') : null,
        owned ? s['username']?.toString() : null,
        owned ? s['password']?.toString() : null);
  }

  bool get expired => expires != null && !expires!.isAfter(DateTime.now());
  bool get active => state == '已开通' && !expired;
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

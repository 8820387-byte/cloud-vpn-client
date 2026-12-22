import 'preferences.dart';

/// Only existing, authenticated shared members of the provider's auto pool.
/// Never turn a dedicated subscription into a shared-exit subscription.
class TcpFallback {
  static const auto = '🚀 自动选择';
  static const _pref = 'cloud.tcpFallback.v1.';

  static Future<bool> enabled(String profile) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    return prefs?.getBool('$_pref$profile') == true;
  }

  static Future<void> save(String profile, bool enable) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (await prefs?.setBool('$_pref$profile', enable) != true) {
      throw StateError('storage');
    }
  }

  static bool apply(Map<String, dynamic> config) {
    final groups = config['proxy-groups'];
    final nodes = config['proxies'];
    if (groups is! List || nodes is! List) return false;
    // 仅跳过独享订阅，避免误伤普通共享订阅里自带的「共享住宅」节点
    if ([...groups, ...nodes]
        .whereType<Map>()
        .any((g) => RegExp('🔒|独享').hasMatch(g['name']?.toString() ?? ''))) {
      return false;
    }
    final pools =
        groups.whereType<Map>().where((g) => g['name'] == auto).toList();
    if (pools.length != 1) return false;
    final pool = pools.single;
    if (!['fallback', 'url-test'].contains(pool['type']) ||
        pool['proxies'] is! List ||
        pool.containsKey('use') ||
        pool['include-all'] == true ||
        pool['include-all-proxies'] == true) {
      return false;
    }
    for (final name in ['Cloud', 'GLOBAL']) {
      final selectors = groups.whereType<Map>().where((g) => g['name'] == name);
      if (selectors.length != 1 ||
          selectors.single['type'] != 'select' ||
          selectors.single['proxies'] is! List ||
          !(selectors.single['proxies'] as List).contains(auto)) {
        return false;
      }
    }
    final eligible = nodes
        .whereType<Map>()
        .where((node) {
          if (node['dialer-proxy'] != null ||
              node['skip-cert-verify'] == true) {
            return false;
          }
          final network = node['network'] ?? 'tcp';
          return (node['type'] == 'anytls' ||
              (node['type'] == 'vless' &&
                  node['tls'] == true &&
                  ['tcp', 'ws', 'grpc', 'http', 'h2', 'xhttp']
                      .contains(network)) ||
              node['type'] == 'trojan' &&
                  ['tcp', 'ws', 'grpc'].contains(network));
        })
        .map((p) => p['name'])
        .whereType<String>()
        .toSet();
    final candidates = (pool['proxies'] as List)
        .whereType<String>()
        .where(eligible.contains)
        .toSet()
        .toList();
    if (candidates.isEmpty) return false;
    pool['proxies'] = candidates;
    if (pool.containsKey('prefer-verified')) {
      // The Hysteria2 member has been removed in emergency TCP mode.
      pool['prefer-verified'] = candidates.length < 3 ? candidates.length : 3;
    }
    return true;
  }
}

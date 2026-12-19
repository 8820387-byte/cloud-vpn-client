import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'cloud_pins.dart';
import 'private_profile.dart';

/// Only used for the official, hidden four-transport fallback. Never inject a
/// server or change the user's selected group, regional order or permissions.
class VerifiedRoutes {
  static const _auto = '🚀 自动选择';
  static final _sha256 = RegExp(r'^[0-9a-f]{64}$');
  static final _private = RegExp('独享|住宅|链式|🔒|解锁|聚合');

  static String? identity(Map node) {
    final fields = ['name', 'server', 'ports', 'sni'].map((k) => node[k]);
    if (fields.any((v) =>
        v is! String || v.isEmpty || v.contains('\n') || v.contains('\r'))) {
      return null;
    }
    return sha256.convert(utf8.encode(fields.join('\n'))).toString();
  }

  static bool apply(Map<String, dynamic> config, String source,
      {Map<String, (String, int, int)> pins = cloudPins, DateTime? now}) {
    if (!privateProfileEnabled || profileCredential(source) == null) {
      return false;
    }
    final groups = config['proxy-groups'];
    final proxies = config['proxies'];
    if (groups is! List || proxies is! List) return false;
    final candidates = groups.whereType<Map>().where((g) => g['name'] == _auto);
    if (candidates.length != 1) return false;
    final group = candidates.single;
    final names = group['proxies'];
    if (group['type'] != 'fallback' ||
        group['hidden'] != true ||
        group.containsKey('use') ||
        group['include-all'] == true ||
        group['include-all-proxies'] == true ||
        group['include-all-providers'] == true ||
        names is! List ||
        names.length < 4 ||
        names.any((n) => n is! String) ||
        names.toSet().length != names.length) {
      return false;
    }

    final index = <String, Map>{};
    for (final node in proxies.whereType<Map>()) {
      final name = node['name'];
      if (name is! String || index.containsKey(name)) return false;
      index[name] = node;
    }
    final nested = <String, Map>{};
    for (final g in groups.whereType<Map>()) {
      final name = g['name'];
      if (name is! String ||
          nested.containsKey(name) ||
          index.containsKey(name)) {
        return false;
      }
      nested[name] = g;
    }
    // Only the first four positions are negotiated transports. Legacy
    // providers can put regional and load-balance groups after those.
    for (final name in names.cast<String>().take(4)) {
      final node = index[name];
      if (node == null ||
          node['dialer-proxy'] != null ||
          _private.hasMatch(name) ||
          !['hysteria2', 'anytls', 'vless', 'trojan'].contains(node['type'])) {
        return false;
      }
    }
    final first = index[names[0]]!;
    final edge = index[names[1]]!;
    final reality = index[names[2]]!;
    final xhttp = index[names[3]]!;
    if (first['type'] != 'hysteria2' ||
        edge['type'] != 'anytls' ||
        reality['type'] != 'vless' ||
        reality['network'] != 'tcp' ||
        reality['reality-opts'] is! Map ||
        reality['tls'] != true ||
        xhttp['type'] != 'vless' ||
        xhttp['network'] != 'xhttp' ||
        xhttp['tls'] != true ||
        [edge, reality, xhttp].any((n) =>
            n['skip-cert-verify'] != null && n['skip-cert-verify'] != false)) {
      return false;
    }

    final epoch = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final visited = <String, bool>{};
    bool verified(String name) {
      if (visited.containsKey(name)) return visited[name]!;
      visited[name] = false; // break cycles
      if (RegExp('独享|住宅|链式|🔒').hasMatch(name)) return false;
      final node = index[name];
      if (node == null) {
        final child = nested[name];
        final members = child?['proxies'];
        if (child == null ||
            child['hidden'] != true ||
            !['fallback', 'load-balance'].contains(child['type']) ||
            child.containsKey('use') ||
            child['include-all'] == true ||
            child['include-all-proxies'] == true ||
            child['include-all-providers'] == true ||
            members is! List ||
            members.isEmpty) {
          return false;
        }
        // Never alter a nested group's membership or manual selection.
        // Keep it in auto only when every possible exit is accounted for.
        return visited[name] = members.every((m) => m is String && verified(m));
      }
      if (node['dialer-proxy'] != null ||
          !['hysteria2', 'anytls', 'vless', 'trojan'].contains(node['type'])) {
        return false;
      }
      final skip = node['skip-cert-verify'];
      if (node['type'] == 'hysteria2' && skip != null && skip != false) {
        final id = identity(node);
        final binding = id == null ? null : pins[id];
        if (binding == null ||
            !_sha256.hasMatch(binding.$1) ||
            epoch < binding.$2 ||
            epoch >= binding.$3 ||
            (node.containsKey('fingerprint') &&
                node['fingerprint'] != binding.$1)) {
          // Never silently accept a changed leaf or an unknown self-signed route.
          return false;
        }
        node['fingerprint'] = binding.$1;
        node['skip-cert-verify'] = false;
      }
      return visited[name] = (node['skip-cert-verify'] == null ||
              node['skip-cert-verify'] == false) &&
          (node['type'] != 'vless' || node['tls'] == true);
    }

    final kept = names.cast<String>().where(verified).toList();
    group['proxies'] = kept;
    group['prefer-verified'] = kept.first == names.first ? 4 : 3;
    return true;
  }
}

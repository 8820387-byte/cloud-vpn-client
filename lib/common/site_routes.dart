import 'dart:io';

import 'preferences.dart';

String? normalizeDomain(String input) {
  var host = input.trim().toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.length > 253 ||
      !host.contains('.') ||
      InternetAddress.tryParse(host) != null) {
    return null;
  }
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  final parts = host.split('.');
  if (!parts.every(label.hasMatch) || int.tryParse(parts.last) != null) {
    return null;
  }
  return host;
}

enum SiteRoute { proxy, direct }

class SiteRoutes {
  static const _key = 'cloud3SiteRoutes';
  final Map<String, SiteRoute> entries = {};

  static Future<SiteRoutes> load() async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    final routes = SiteRoutes();
    for (final row in prefs?.getStringList(_key) ?? const <String>[]) {
      final fields = row.split(',');
      if (fields.length != 2) continue;
      final host = normalizeDomain(fields.first);
      final route =
          SiteRoute.values.where((r) => r.name == fields.last).firstOrNull;
      if (host != null && route != null) routes.entries[host] = route;
    }
    return routes;
  }

  Future<bool> save() async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    return await prefs?.setStringList(_key, [
          for (final e in entries.entries) '${e.key},${e.value.name}',
        ]) ??
        false;
  }

  // A specific subdomain takes precedence over a parent suffix.
  List<String> get rules {
    final hosts = entries.keys.where((h) => normalizeDomain(h) == h).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return [
      for (final host in hosts)
        'DOMAIN-SUFFIX,$host,${entries[host] == SiteRoute.proxy ? 'Cloud' : 'DIRECT'}',
    ];
  }
}

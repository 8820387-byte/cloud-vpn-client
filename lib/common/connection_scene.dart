import 'dart:convert';

import '../enum/enum.dart';
import 'preferences.dart';

class ConnectionScene {
  final String label;
  final Mode mode;
  final String route;
  final bool blockAds;

  const ConnectionScene(this.label, this.mode, this.route, this.blockAds);

  static ConnectionScene? parse(String value) {
    try {
      final row = jsonDecode(value);
      if (row is! List ||
          row.length != 4 ||
          row[0] is! String ||
          row[2] is! String ||
          row[3] is! bool) {
        return null;
      }
      final name = (row[0] as String).trim();
      final route = row[2] as String;
      final mode = Mode.values.where((m) => m.name == row[1]).firstOrNull;
      if (mode == null ||
          mode == Mode.direct ||
          name.isEmpty ||
          name.length > 40 ||
          route.isEmpty ||
          route.length > 100 ||
          ['DIRECT', 'REJECT', 'GLOBAL', 'Cloud'].contains(route) ||
          route.contains('://')) {
        return null;
      }
      return ConnectionScene(name, mode, route, row[3]);
    } on FormatException {
      return null;
    }
  }

  String encode() => jsonEncode([label, mode.name, route, blockAds]);

  static Future<List<ConnectionScene>> load(String id) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    return (prefs?.getStringList('cloud.scenes.$id') ?? const <String>[])
        .map(parse)
        .whereType<ConnectionScene>()
        .toList();
  }

  static Future<void> store(String id, List<ConnectionScene> next) async {
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (await prefs?.setStringList(
            'cloud.scenes.$id', next.map((x) => x.encode()).toList()) !=
        true) {
      throw StateError('storage');
    }
  }
}

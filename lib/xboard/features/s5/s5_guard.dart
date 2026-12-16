import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart' show Group;

typedef S5Entry = ({String front, int? ms});

/// A server observation, never a claim about the device's current public IP.
class S5Guard {
  final String state;
  final DateTime? checkedAt;
  final DateTime? validUntil;
  final Map<String, S5Entry> entries;

  const S5Guard._(this.state, this.checkedAt, this.validUntil, this.entries);
  static const unavailable = S5Guard._('unavailable', null, null, {});

  static DateTime? _timestamp(Object? value) =>
      value is int && value > 0 && value < 100000000000
          ? DateTime.fromMillisecondsSinceEpoch(value * 1000)
          : null;

  static S5Guard parse(Object? data, String expectedExit) {
    if (data is! Map || data['version'] != 1) return unavailable;
    if (data['state'] == 'blocked' || data['state'] == 'checking') {
      return S5Guard._(data['state'], _timestamp(data['checked_at']), null, {});
    }
    final observed = data['exit_ip'];
    final checked = _timestamp(data['checked_at']);
    final until = _timestamp(data['valid_until']);
    final candidates = data['candidates'];
    if (data['state'] != 'verified' ||
        observed is! String ||
        observed.contains('%') ||
        expectedExit.contains('%') ||
        checked == null ||
        until == null ||
        !until.isAfter(checked) ||
        candidates is! List ||
        candidates.isEmpty) {
      return unavailable;
    }
    final ip = InternetAddress.tryParse(expectedExit);
    if (ip == null ||
        ip.isLoopback ||
        ip.isMulticast ||
        ip.isLinkLocal ||
        ip == InternetAddress.anyIPv4 ||
        ip == InternetAddress.anyIPv6 ||
        ip != InternetAddress.tryParse(observed)) {
      return unavailable;
    }

    // A duplicate, even a failed one, would make the name ambiguous.
    final names = <String>{};
    final entries = <String, S5Entry>{};
    for (final item in candidates) {
      if (item is! Map || item['ok'] is! bool) return unavailable;
      final name = item['name'];
      if (name is! String || name.trim().isEmpty || !names.add(name)) {
        return unavailable;
      }
      if (item['ok'] != true) continue;
      final front = item['front_name'];
      final ms = item['ms'];
      entries[name] = (
        front: front is String && front.trim().isNotEmpty ? front : '已验证入口',
        ms: ms is int && ms > 0 ? ms : null,
      );
    }
    if (entries.isEmpty) return unavailable;
    return S5Guard._('verified', checked, until, Map.unmodifiable(entries));
  }

  bool verifiedAt(DateTime now) =>
      state == 'verified' &&
      !now.isBefore(checkedAt!) &&
      now.isBefore(validUntil!);

  /// Require exactly the authorized leaf proxies, never another selector,
  /// a partial subscription, or a group containing a failed entrance.
  Group? match(List<Group> groups, DateTime now) {
    if (!verifiedAt(now) || entries.length < 2) return null;
    final roots = groups.where((g) => g.name == 'GLOBAL');
    if (roots.length != 1 || roots.single.type != GroupType.Selector) {
      return null;
    }
    final matches = groups.where((g) {
      if (g.type != GroupType.Fallback ||
          g.all.length != entries.length ||
          !entries.containsKey(g.now)) {
        return false;
      }
      final names = <String>{};
      return g.all.every((p) =>
          p.type == 'Hysteria2' &&
          entries.containsKey(p.name) &&
          names.add(p.name));
    });
    if (matches.length != 1) return null;
    final selected = matches.single;
    final members = roots.single.all.where((p) => p.name == selected.name);
    if (members.length != 1 ||
        members.single.type != 'Fallback' ||
        groups.where((g) => g.name == selected.name).length != 1) {
      return null;
    }
    return selected;
  }
}

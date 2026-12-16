/// GLOBAL may be a user-defined selector containing only leaf proxies.
/// Keep the original proxy map intact: groups can reference each other.
List<Map<String, dynamic>> decodeProxyGroups(
  Map proxies,
  Iterable<String> groupTypes,
) {
  final types = groupTypes.toSet();
  final global = proxies['GLOBAL'];
  final names = <String>{
    'GLOBAL',
    'Cloud',
    if (global is Map && global['all'] is List)
      ...(global['all'] as List).whereType<String>(),
    ...proxies.keys.whereType<String>(),
  };
  final groups = <Map<String, dynamic>>[];
  for (final name in names) {
    final group = proxies[name];
    if (group is! Map || !types.contains(group['type'])) continue;
    final members = group['all'];
    if (members is! List) continue;
    final children = <Map<String, dynamic>>[];
    for (final key in members.whereType<String>()) {
      final child = proxies[key];
      if (child is! Map || child['type'] is! String) continue;
      children.add({
        'name': key,
        'type': child['type'],
        if (child['now'] is String) 'now': child['now'],
      });
    }
    groups.add({
      ...Map<String, dynamic>.from(group),
      'name': name,
      'hidden': group['hidden'] == true,
      'all': children,
    });
  }
  return groups;
}

/// Cloud publishes two identical entry selectors. Synchronize only this
/// pair, leaving independent policy groups (AI, domestic, etc.) untouched.
String? mirrorSelector(
  String group,
  String choice,
  Map<String, Iterable<String>> selectors,
) {
  if (choice.isEmpty || (group != 'Cloud' && group != 'GLOBAL')) return null;
  final other = group == 'Cloud' ? 'GLOBAL' : 'Cloud';
  final members = selectors[group]?.toSet();
  final peer = selectors[other]?.toSet();
  if (members == null ||
      peer == null ||
      !members.contains(choice) ||
      members.length != peer.length ||
      !members.containsAll(peer)) {
    return null;
  }
  return other;
}

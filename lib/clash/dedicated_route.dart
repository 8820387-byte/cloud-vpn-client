import '../enum/enum.dart';
import '../models/common.dart';

const dedicatedGroup = '🔒 我的独享';
const dedicatedSelectors = ['GLOBAL', 'Cloud'];

// Some subscriptions identify each order with a suffix. Never guess between
// multiple orders, or treat an individual entry as a group.
String? dedicatedTarget(List<Group> groups) {
  if (groups.getGroup(dedicatedGroup) != null) return dedicatedGroup;
  final names = groups
      .map((g) => g.name)
      .where((name) => name.startsWith('$dedicatedGroup · '))
      .toSet();
  if (names.length == 1) return names.single;
  final selected = groups.getGroup('GLOBAL')?.now;
  return names.contains(selected) ? selected : null;
}

bool dedicatedSelected(List<Group> groups, String target) =>
    groups.getGroup(target) != null &&
    dedicatedSelectors.every((name) => groups.getGroup(name)?.now == target);

Future<List<Group>> selectDedicatedRoute({
  required String target,
  required Future<List<Group>> Function() read,
  required Future<String> Function(String, String) select,
}) async {
  final groups = await read();
  if (groups.getGroup(target) == null ||
      !dedicatedSelectors.every((name) {
        final group = groups.getGroup(name);
        return group != null &&
            group.type == GroupType.Selector &&
            group.all.any((p) => p.name == target);
      })) {
    throw StateError('Dedicated route unavailable');
  }
  // The selectors can have different member lists, so ordinary mirroring
  // cannot guarantee both are set.
  for (final name in dedicatedSelectors) {
    if (groups.getGroup(name)?.now != target &&
        (await select(name, target)).isNotEmpty) {
      throw StateError('Dedicated route rejected');
    }
  }
  final live = await read();
  if (!dedicatedSelected(live, target)) {
    throw StateError('Dedicated route not confirmed');
  }
  return live;
}

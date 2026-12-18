import '../models/common.dart';

/// Session-only totals. The core reports cumulative counters for live sockets.
class HostTraffic {
  Map<String, int> _previous = {};
  final _totals = <String, int>{};

  void sample(Iterable<Connection> connections) {
    final current = <String, int>{};
    for (final connection in connections) {
      final metadata = connection.metadata;
      final host =
          (metadata.host.isEmpty ? metadata.destinationIP : metadata.host)
              .trim()
              .toLowerCase();
      if (host.isEmpty) continue;
      final bytes =
          ((connection.upload ?? 0) + (connection.download ?? 0)).toInt();
      final previous = _previous[connection.id] ?? 0;
      current[connection.id] = bytes;
      final delta = bytes < previous ? bytes : bytes - previous;
      if (delta > 0) _totals[host] = (_totals[host] ?? 0) + delta;
    }
    _previous = current;
  }

  List<MapEntry<String, int>> get top {
    final ranked = _totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return ranked.take(10).toList();
  }
}

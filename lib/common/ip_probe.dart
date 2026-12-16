import 'dart:async';

/// Ignore individual lookup failures. Complete even when every source fails
/// or an upstream server accepts a connection without ever sending a reply.
Future<T?> firstValidProbe<T extends Object>(
  Iterable<Future<T?> Function()> probes, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final requests = probes.toList();
  if (requests.isEmpty) return null;
  var remaining = requests.length;
  final result = Completer<T?>();
  for (final probe in requests) {
    Future<T?>.sync(probe).then((value) {
      if (value != null && !result.isCompleted) result.complete(value);
    }, onError: (Object _) {
      // A failed response is not evidence about the current route.
    }).whenComplete(() {
      if (--remaining == 0 && !result.isCompleted) result.complete(null);
    });
  }
  return result.future.timeout(timeout, onTimeout: () => null);
}

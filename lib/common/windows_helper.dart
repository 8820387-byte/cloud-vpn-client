import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart';

/// 从 `reg query … /v ImagePath` 的输出里取出服务登记的程序路径。
String? helperPathFrom(String output) {
  final match = RegExp(r'ImagePath\s+REG_\w+\s+(.+)').firstMatch(output);
  final path = match?[1]?.replaceAll('"', '').trim();
  return path == null || path.isEmpty ? null : path;
}

/// 原版 FlClash 用同名服务。只有自家的旧副本、或程序已经不存在的登记才能接管；
/// 装在 Program Files 里的安装版也不让给别处的便携版。
Future<bool> canReplaceHelper(String registered, String wanted,
    {List<String> protected = const []}) async {
  if (equals(registered.toLowerCase(), wanted.toLowerCase())) return true;
  if (!await File(registered).exists()) return true;
  final path = canonicalize(registered);
  for (final root in protected) {
    if (root.isNotEmpty && isWithin(canonicalize(root), path)) return false;
  }
  final app = File(join(dirname(registered), 'data', 'app.so'));
  if (!await app.exists()) return false;
  return _contains(await app.readAsBytes(), utf8.encode('cloud.ihezu.me'));
}

/// 停掉旧助手，把登记改到 [helper] 再启动。路径里有命令行特殊字符时返回 null。
String? replaceHelperCommand(String service, String helper) {
  if (RegExp(r'[&|<>^%!"]').hasMatch(helper)) return null;
  return '/c sc stop $service & ping -n 3 127.0.0.1 >nul & '
      'sc config $service start= auto binPath= "\\"$helper\\"" && sc start $service';
}

bool _contains(Uint8List data, List<int> pattern) {
  final first = pattern.first;
  for (var i = data.indexOf(first);
      i >= 0 && i + pattern.length <= data.length;
      i = data.indexOf(first, i + 1)) {
    var n = 1;
    while (n < pattern.length && data[i + n] == pattern[n]) {
      n++;
    }
    if (n == pattern.length) return true;
  }
  return false;
}

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart';

const _prefsName = 'shared_preferences.json';
const _plainPassword = 'flutter.xboard_saved_password';

/// Windows 版在 3.1.5 改名后换了数据文件夹，旧文件夹里的登录、设置没有带过来，
/// 还留着明文密码。必须在读取任何配置之前调用；失败不影响启动，下次再试。
Future<void> adoptLegacyData(Future<String> Function() currentPath) async {
  if (!Platform.isWindows) return;
  final roaming = Platform.environment['APPDATA'];
  if (roaming == null || roaming.isEmpty) return;
  try {
    final old = Directory(join(roaming, 'iHezu Cloud', 'Cloud'));
    if (!await old.exists()) return;
    await moveLegacyData(old, Directory(await currentPath()));
  } catch (_) {}
}

/// 新文件夹没有数据时先导入，再从旧文件删掉明文密码；已经用过新版就只删密码。
Future<void> moveLegacyData(Directory old, Directory current) async {
  if (equals(old.path, current.path)) return;
  final source = File(join(old.path, _prefsName));
  if (!await source.exists()) return;
  final values = jsonDecode(await source.readAsString());
  if (values is! Map<String, dynamic>) return;

  final target = File(join(current.path, _prefsName));
  if (!await target.exists()) {
    final profiles = Directory(join(old.path, 'profiles'));
    if (await profiles.exists()) {
      final into = Directory(join(current.path, 'profiles'));
      await into.create(recursive: true);
      await for (final file in profiles.list(followLinks: false)) {
        if (file is! File || extension(file.path) != '.yaml') continue;
        await file.copy(join(into.path, basename(file.path)));
      }
    }
    // 配置最后写入：中途断掉时新文件夹仍算没有数据，下次会重新导入。
    await _replace(target, jsonEncode(_withCurrentTunName(values)));
  }
  if (values.containsKey(_plainPassword)) {
    await _replace(source, jsonEncode({...values}..remove(_plainPassword)));
  }
}

Future<void> _replace(File file, String text) async {
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(text, flush: true);
  await temp.rename(file.path);
}

/// 旧版的网卡名带句点，现在的版本和防护规则都只认 `Cloud`。
Map<String, dynamic> _withCurrentTunName(Map<String, dynamic> values) {
  final raw = values['flutter.config'];
  if (raw is! String) return values;
  try {
    final config = jsonDecode(raw);
    final tun = config['patchClashConfig']?['tun'];
    if (tun is! Map || tun['device'] != 'Cloud.') return values;
    tun['device'] = 'Cloud';
    return {...values, 'flutter.config': jsonEncode(config)};
  } on FormatException {
    return values;
  }
}

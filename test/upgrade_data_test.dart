import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/legacy_data.dart';
import 'package:fl_clash/common/windows_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';

const _pw = 'flutter.xboard_saved_password';

void main() {
  late Directory root, old, now;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('yl数据');
    old = await Directory(join(root.path, 'old', 'profiles')).create(recursive: true);
    old = old.parent;
    now = await Directory(join(root.path, 'now')).create();
  });
  tearDown(() => root.delete(recursive: true));

  File prefs(Directory d) => File(join(d.path, 'shared_preferences.json'));
  Map<String, dynamic> read(Directory d) => jsonDecode(prefs(d).readAsStringSync());
  final config = jsonEncode({
    'currentProfileId': 'p1',
    'patchClashConfig': {'mixed-port': 7890, 'tun': {'enable': true, 'device': 'Cloud.'}},
  });
  void seed() {
    prefs(old).writeAsStringSync(jsonEncode({
      'flutter.config': config, 'flutter.xboard_token': '令牌', _pw: 'plain-1',
    }));
    File(join(old.path, 'profiles', 'p1.yaml')).writeAsStringSync('a: 1');
  }

  group('旧数据文件夹', () {
    test('首次打开带来登录、设置和订阅，并清掉旧明文密码', () async {
      seed();
      await moveLegacyData(old, now);
      final got = read(now);
      expect(got['flutter.xboard_token'], '令牌');
      expect(got[_pw], 'plain-1'); // 交给启动后的加密转换处理
      final c = jsonDecode(got['flutter.config']);
      expect(c['patchClashConfig'], {'mixed-port': 7890, 'tun': {'enable': true, 'device': 'Cloud'}});
      expect(File(join(now.path, 'profiles', 'p1.yaml')).readAsStringSync(), 'a: 1');
      expect(prefs(old).readAsStringSync(), isNot(contains('plain-1')));
      expect(read(old)['flutter.config'], config);
      expect(now.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    });

    test('已经用过新版时只删旧密码，不动新数据', () async {
      seed();
      prefs(now).writeAsStringSync('{"flutter.xboard_token":"new"}');
      await moveLegacyData(old, now);
      expect(prefs(now).readAsStringSync(), '{"flutter.xboard_token":"new"}');
      expect(File(join(now.path, 'profiles', 'p1.yaml')).existsSync(), false);
      expect(read(old).containsKey(_pw), false);
      final stamp = prefs(old).readAsStringSync();
      await moveLegacyData(old, now);
      expect(prefs(old).readAsStringSync(), stamp);
    });

    test('写入失败时保留旧密码，下次可以重试', () async {
      seed();
      final blocked = await Directory('${prefs(now).path}.tmp').create();
      await expectLater(moveLegacyData(old, now), throwsA(isA<FileSystemException>()));
      expect(read(old)[_pw], 'plain-1');
      await blocked.delete();
      await moveLegacyData(old, now);
      expect(read(now)['flutter.xboard_token'], '令牌');
      expect(read(old).containsKey(_pw), false);
    });

    test('旧文件损坏或不存在时什么都不做', () async {
      await moveLegacyData(old, now);
      expect(prefs(now).existsSync(), false);
      prefs(old).writeAsStringSync('{坏');
      await expectLater(moveLegacyData(old, now), throwsFormatException);
      expect(prefs(now).existsSync(), false);
    });
  });

  group('助手接管', () {
    Future<String> copy(String name, {String? app}) async {
      final dir = await Directory(join(root.path, name, 'data')).create(recursive: true);
      if (app != null) File(join(dir.path, 'app.so')).writeAsStringSync(app);
      final exe = File(join(dir.parent.path, 'FlClashHelperService.exe'))..writeAsStringSync('x');
      return exe.path;
    }

    test('只接管自家旧副本和已丢失的登记', () async {
      final wanted = await copy('new', app: 'cloud.ihezu.me');
      final ours = await copy('旧 版', app: 'ccloud.ihezu.cloud.ihezu.me!');
      expect(await canReplaceHelper(ours, wanted), true);
      expect(await canReplaceHelper(join(root.path, 'gone.exe'), wanted), true);
      expect(await canReplaceHelper(wanted.toUpperCase(), wanted), true);
      expect(await canReplaceHelper(await copy('fl', app: 'flclash cloud.ihezu'), wanted), false);
      expect(await canReplaceHelper(await copy('bare'), wanted), false);
      expect(await canReplaceHelper(ours, wanted, protected: ['', root.path]), false);
    });

    test('解析登记路径并生成安全的命令', () {
      expect(helperPathFrom('\r\nHKEY\r\n    ImagePath    REG_EXPAND_SZ    "C:\\Program Files\\Cloud\\a.exe"\r\n'),
          r'C:\Program Files\Cloud\a.exe');
      expect(helperPathFrom('ERROR'), null);
      expect(replaceHelperCommand('S', r'D:\我的 VPN\a.exe'),
          contains(r'binPath= "\"D:\我的 VPN\a.exe\"" && sc start S'));
      for (final bad in [r'D:\a&b\a.exe', r'D:\%x%\a.exe', r'D:\a^b\a.exe']) {
        expect(replaceHelperCommand('S', bad), null);
      }
    });
  });
}

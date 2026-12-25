import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/secret_box.dart';
import 'package:fl_clash/xboard/core/core.dart';
import 'package:fl_clash/xboard/infrastructure/http/user_agent_config.dart';
import 'package:fl_clash/xboard/infrastructure/infrastructure.dart';
import 'package:fl_clash/xboard/services/storage/xboard_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:shared_preferences/shared_preferences.dart';

class _Box extends SecretBox {
  _Box({this.fail = false, this.supported = true});
  bool fail, supported;
  int forgot = 0;
  @override
  Future<String?> seal(String v) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (fail) throw TimeoutException('x');
    return supported ? 'box:${v.split('').reversed.join()}' : null;
  }

  @override
  Future<String?> open(String s) async =>
      s.startsWith('box:') ? s.substring(4).split('').reversed.join() : null;
  @override
  Future<void> forget() async => forgot++;
}

const _old = 'xboard_saved_password';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(XBoardStorageService, SharedPreferences)> start(
      Map<String, Object> values, SecretBox box) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    return (XBoardStorageService(SharedPrefsStorage(prefs), box: box), prefs);
  }

  bool leaks(SharedPreferences p, String secret) =>
      p.getKeys().any((k) => '${p.get(k)}'.contains(secret));

  group('保存的密码', () {
    test('只写入密文，并能读回', () async {
      final (s, p) = await start({}, _Box());
      expect((await s.saveCredentials('a@b.c', 'pässwörd密码', true)).dataOrNull, true);
      expect(leaks(p, 'pässwörd密码'), false);
      expect(await s.getSavedPassword(), 'pässwörd密码');
      expect(await s.getSavedEmail(), 'a@b.c');
    });

    test('旧版明文自动迁移，并发读取也不会丢', () async {
      final (s, p) = await start(
          {_old: 'secret-1', 'xboard_remember_password': true}, _Box());
      final all = await Future.wait(
          [s.migrateSavedPassword(), s.getSavedPassword(), s.getSavedPassword()]);
      expect(all.skip(1), ['secret-1', 'secret-1']);
      expect(p.containsKey(_old), false);
      expect(leaks(p, 'secret-1'), false);
    });

    test('系统加密临时失败时先保留，下次再迁移', () async {
      final box = _Box(fail: true);
      final (s, p) = await start({_old: 'secret-1'}, box);
      expect(await s.getSavedPassword(), 'secret-1');
      box.fail = false;
      expect(await s.getSavedPassword(), 'secret-1');
      expect(p.containsKey(_old), false);
    });

    test('不支持加密的系统不保存密码', () async {
      final (s, p) = await start({_old: 'secret-1'}, _Box(supported: false));
      expect(await s.getSavedPassword(), null);
      expect(leaks(p, 'secret-1'), false);
      await s.saveCredentials('a@b.c', 'secret-2', true);
      expect(leaks(p, 'secret-2'), false);
    });

    test('加密失败不会退回明文', () async {
      final (s, p) = await start({}, _Box(fail: true));
      await s.saveCredentials('a@b.c', 'secret-2', true);
      expect(leaks(p, 'secret-2'), false);
    });

    test('取消记住密码和退出时清除', () async {
      final box = _Box();
      final (s, p) = await start({}, box);
      await s.saveCredentials('a@b.c', 'secret-1', true);
      await s.saveCredentials('a@b.c', '', false);
      expect(await s.getSavedPassword(), null);
      await s.saveCredentials('a@b.c', 'secret-1', true);
      await s.clearSavedCredentials();
      expect(p.getKeys(), isEmpty);
      expect(box.forgot, 2);
    });

    test('Windows DPAPI 真实加解密', () async {
      const box = DpapiBox();
      for (final v in ['p4ss-w0rd!', 'pässwörd密码🔑', 'x' * 4000]) {
        final sealed = (await box.seal(v))!;
        expect(sealed.contains(v), false);
        expect(await box.open(sealed), v);
        expect(await box.open('${sealed.substring(0, sealed.length - 8)}AAAAAAA='), null);
      }
      expect(await box.open('secret-1'), null);
      expect(await box.open('dpapi1:@@'), null);
    }, skip: !Platform.isWindows);
  });

  group('报错提示', () {
    final cases = <Object, String>{
      sdk.ApiException('邮箱或密码错误', 500): '邮箱或密码错误',
      sdk.ApiException('创建订单失败: XBoardException(500): 您有未付款订单'): '创建订单失败: 您有未付款订单',
      sdk.ApiException('Incorrect email or password', 500): 'Incorrect email or password',
      sdk.NetworkException('Network error: SocketException: Failed host lookup: \'cloud.ihezu.me\''): '网络连接失败，请检查网络后重试',
      sdk.NetworkException('DioException [connection timeout]: took longer than 0:00:30'): '连接超时，请稍后重试',
      XBoardNetworkException(message: '请求失败', statusCode: 502, url: 'https://cloud.ihezu.me/x'): '请求失败',
      XBoardAuthException(message: '登录已过期'): '登录已过期',
      const SocketException('x'): '网络连接失败，请检查网络后重试',
      TimeoutException('x'): '连接超时，请稍后重试',
      const HandshakeException('x'): '安全连接失败，请检查系统时间或更换网络',
      Exception('注册失败'): '注册失败',
      UnimplementedError('发送验证码功能暂时不可用'): '发送验证码功能暂时不可用',
      StateError('XBoardConfig not initialized. Call initialize() first.'): '操作失败，请稍后重试',
      const FormatException('Invalid JSON format {'): '操作失败，请稍后重试',
      TypeError(): '操作失败，请稍后重试',
    };
    cases.forEach((e, want) => test(want, () => expect(errorText(e), want)));

    test('任何内部异常都不带面板名称和网址', () {
      for (final e in cases.keys) {
        expect(errorText(e), isNot(matches(RegExp('xboard|flclash|exception|http', caseSensitive: false))));
      }
    });
  });

  test('订阅标识不带面板名，仍被服务端识别为 FlClash', () async {
    expect(await UserAgentConfig.get(UserAgentScenario.subscription), 'FlClash');
    expect(await UserAgentConfig.get(UserAgentScenario.subscriptionRacing), 'FlClash/1.0 (YueLian VPN)');
  });
}

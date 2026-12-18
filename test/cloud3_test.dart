import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/diagnostics.dart';
import 'package:fl_clash/common/host_traffic.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/common/site_routes.dart';
import 'package:fl_clash/common/vpn_pause.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/xboard/features/subscription/widgets/ip_passport.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fl_clash/models/clash_config.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/xboard/features/payment/models/checkout_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pause uses an absolute deadline, fires once and supports cancellation',
      () {
    var resumes = 0;
    final pause = PauseCountdown(() async {
      resumes++;
    });
    addTearDown(pause.dispose);
    final now = DateTime.now();
    for (final minutes in [5, 30, 60]) {
      final until = now.add(Duration(minutes: minutes));
      pause.start(until);
      pause.tick(now);
      expect(pause.value, minutes * 60);
      pause.tick(until.subtract(const Duration(milliseconds: 100)));
      expect(pause.value, 1);
      pause.cancel();
      pause.tick(until);
    }
    expect(resumes, 0);
    pause.start(now.add(const Duration(minutes: 5)));
    pause.tick(now.add(const Duration(minutes: 8)));
    pause.tick(now.add(const Duration(minutes: 9)));
    expect(resumes, 1);
    expect(pause.value, isNull);
  });

  test('a restored pause keeps the deadline and manual resume clears it',
      () async {
    SharedPreferences.setMockInitialValues({});
    final first = PauseCountdown(() async => fail('unexpected expiry'));
    await first.schedule(const Duration(minutes: 5));
    first.dispose();
    final restored = PauseCountdown(() async => fail('unexpected expiry'));
    addTearDown(restored.dispose);
    expect(await restored.restore(), isTrue);
    expect(restored.value, inInclusiveRange(295, 300));
    restored.cancel();
    expect(await restored.restore(), isFalse);
  });

  test('site rules normalize, round trip locally and put subdomains first',
      () async {
    SharedPreferences.setMockInitialValues({});
    expect(normalizeDomain(' Example.COM. '), 'example.com');
    for (final bad in [
      '127.0.0.1',
      'https://example.com',
      'a..com',
      'bad-.com',
      'example.com/path',
      'example.com,DIRECT',
      'abc.com\nMATCH,PROXY',
      '*.com'
    ]) {
      expect(normalizeDomain(bad), isNull, reason: bad);
    }
    final routes = SiteRoutes();
    routes.entries['example.com'] = SiteRoute.direct;
    routes.entries['ai.example.com'] = SiteRoute.proxy;
    expect(await routes.save(), isTrue);
    final stored = await SiteRoutes.load();
    expect(stored.rules, [
      'DOMAIN-SUFFIX,ai.example.com,Cloud',
      'DOMAIN-SUFFIX,example.com,DIRECT',
    ]);
    stored.entries.remove('ai.example.com');
    await stored.save();
    expect(
        (await SiteRoutes.load()).rules, ['DOMAIN-SUFFIX,example.com,DIRECT']);
  });

  test('service checks distinguish response, challenge, wrong 204 and timeout',
      () {
    expect(const ServiceProbe(ServiceTarget.chatgpt, 83, code: 200).outcome,
        Outcome.good);
    expect(const ServiceProbe(ServiceTarget.claude, 83, code: 403).outcome,
        Outcome.uncertain);
    expect(const ServiceProbe(ServiceTarget.youtube, 30, code: 200).outcome,
        Outcome.uncertain);
    expect(const ServiceProbe(ServiceTarget.youtube, 30, code: 204).outcome,
        Outcome.good);
    expect(
        const ServiceProbe(ServiceTarget.gemini, 7000, timeout: true).outcome,
        Outcome.failed);
  });

  test(
      'diagnostics whitelist rejects injected credentials and subscription URLs',
      () {
    const secret = 'https://example.org/sub?token=private&password=secret';
    Diagnostics result(String ip, String region) => Diagnostics(
        connected: true,
        mode: Mode.rule,
        ipv6: IPv6Check.unavailable,
        ip: ip,
        country: region,
        probes: const [ServiceProbe(ServiceTarget.chatgpt, 74, code: 200)]);
    final normal = result('203.0.113.8', 'us').report('3.0.0');
    expect(normal, contains('203.0.113.8 · US'));
    expect(normal, contains('ChatGPT 可达 · 74 ms'));
    expect(normal, contains('极速模式'));
    for (final report in [
      normal,
      result(secret, secret).report(secret),
      result('203.0.113.8', 'us\n$secret').report('3.0.0\n$secret')
    ]) {
      expect(
          report,
          isNot(matches(RegExp('token|private|password|secret|https?://|订阅|密码',
              caseSensitive: false))));
    }
  });

  test('traffic adds deltas across sockets and retains closed hosts in Top 10',
      () {
    Connection socket(String id, String host, int upload, int download) =>
        Connection(
            id: id,
            start: DateTime.utc(2026),
            upload: upload,
            download: download,
            chains: const [],
            metadata: Metadata(
                uid: 0,
                network: 'tcp',
                sourceIP: '',
                sourcePort: '',
                destinationIP: '192.0.2.1',
                destinationPort: '',
                host: host,
                process: '',
                remoteDestination: ''));
    final traffic = HostTraffic();
    traffic.sample([
      socket('a', 'Example.com', 10, 100),
      socket('b', 'example.com', 20, 30)
    ]);
    traffic.sample([socket('a', 'Example.com', 20, 120)]);
    traffic
        .sample([for (var i = 0; i < 12; i++) socket('c$i', 'e$i.com', 1, i)]);
    expect(traffic.top.length, 10);
    expect(traffic.top.first.key, 'example.com');
    expect(traffic.top.first.value, 190);
    expect(traffic.top[1].key, 'e11.com');
  });

  test('renewal window spans seven days before expiry through the grace period',
      () {
    final now = DateTime.utc(2026);
    expect(renewalWindow(null, now), isFalse);
    expect(renewalWindow(now.add(const Duration(days: 7)), now), isTrue);
    expect(renewalWindow(now.add(const Duration(days: 7, seconds: 1)), now),
        isFalse);
    expect(renewalWindow(now.subtract(const Duration(hours: 47)), now), isTrue);
    expect(
        renewalWindow(now.subtract(const Duration(hours: 48)), now), isFalse);
  });

  const oldDns = Dns(respectRules: false, defaultNameserver: [
    '223.5.5.5'
  ], nameserver: [
    'https://doh.pub/dns-query',
    'https://dns.alidns.com/dns-query'
  ], proxyServerNameserver: [
    'https://doh.pub/dns-query'
  ], nameserverPolicy: {
    'www.baidu.com': '114.114.114.114',
    '+.internal.crop.com': '10.0.0.1',
    'geosite:cn': 'https://doh.pub/dns-query',
  });
  final old = Config(
      themeProps: defaultThemeProps,
      vpnProps: const VpnProps(allowBypass: true),
      patchClashConfig: const ClashConfig(dns: oldDns));

  test(
      'upgrade persists privacy defaults before marking and respects later user edits',
      () async {
    SharedPreferences.setMockInitialValues({configKey: jsonEncode(old)});
    final prefs = await SharedPreferences.getInstance();
    final loaded =
        Config.compatibleFromJson(jsonDecode(prefs.getString(configKey)!));
    final upgraded = await migrateCloudPrivacy(prefs, loaded);
    expect(upgraded.vpnProps.allowBypass, isFalse);
    expect(upgraded.patchClashConfig.dns, const Dns());
    expect(prefs.getBool('cloud3PrivacyMigrated'), isTrue);
    expect(Config.fromJson(jsonDecode(prefs.getString(configKey)!)), upgraded);
    expect(await migrateCloudPrivacy(prefs, old), old);
  });

  test('legacy standalone patch is migrated before deleting its old key',
      () async {
    SharedPreferences.setMockInitialValues({
      clashConfigKey: jsonEncode(old.patchClashConfig),
    });
    final prefs = await SharedPreferences.getInstance();
    final migrated = await migrateCloudPrivacy(
        prefs, Config(themeProps: defaultThemeProps),
        legacy:
            ClashConfig.fromJson(jsonDecode(prefs.getString(clashConfigKey)!)));
    expect(migrated.patchClashConfig.dns, const Dns());
    expect(prefs.containsKey(clashConfigKey), isFalse);
    expect(Config.fromJson(jsonDecode(prefs.getString(configKey)!)), migrated);
  });

  test('migration leaves explicit DNS overrides and custom resolvers alone',
      () async {
    for (final custom in [
      old.copyWith(overrideDns: true),
      old.copyWith.patchClashConfig
          .dns(nameserver: ['https://custom.test/dns-query']),
      old.copyWith.patchClashConfig
          .dns(nameserverPolicy: {'*.test': '1.1.1.1'}),
    ]) {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final after = await migrateCloudPrivacy(prefs, custom);
      expect(after.patchClashConfig.dns, custom.patchClashConfig.dns);
      expect(after.vpnProps.allowBypass, isFalse);
    }
  });

  test('VPN and DNS defaults agree with JSON deserialization', () {
    expect(const VpnProps().allowBypass, isFalse);
    expect(VpnProps.fromJson({}).allowBypass, isFalse);
    expect(VpnProps.fromJson({'allowBypass': true}).allowBypass, isTrue);
    final dns = Dns.fromJson({});
    expect(dns, const Dns());
    expect(dns.respectRules, isTrue);
    expect(dns.ipv6, isFalse);
    expect(dns.defaultNameserver, ['1.1.1.1', '8.8.8.8']);
    expect(dns.nameserver,
        ['https://1.1.1.1/dns-query', 'https://8.8.8.8/dns-query']);
    expect(dns.proxyServerNameserver,
        ['https://223.5.5.5/dns-query', 'https://1.12.12.12/dns-query']);
    expect(dns.nameserverPolicy, isEmpty);
    expect(Dns.fromJson(jsonDecode(jsonEncode(dns))), dns);
  });

  test('Alipay QR round-trips exactly once through the deep link', () {
    const code = 'https://qr.alipay.com/test?p=a%2Bb&memo=1#ref';
    final link = alipayTarget(code)!;
    expect(link.scheme, 'alipays');
    expect(link.host, 'platformapi');
    expect(link.path, '/startapp');
    expect(link.queryParameters, {'saId': '10000007', 'qrcode': code});
    expect(alipayTarget(link.toString()), link);
    expect(
        checkoutPayload({'type': 1, 'data': link.toString()}), link.toString());
    expect(alipayTarget('https://pay.example/qr', resolved: true), isNull);
    expect(alipayTarget('https://qr.alipay.com/bax123').toString(),
        'alipays://platformapi/startapp?saId=10000007&qrcode=https%3A%2F%2Fqr.alipay.com%2Fbax123');
    expect(alipayTarget('alipay://pay/123')?.queryParameters['qrcode'],
        'alipay://pay/123');
    expect(alipayTarget('https://alipay.com/pay'), isNotNull);
  });

  test('other methods and malformed inputs never trigger Alipay', () {
    for (final text in [
      'weixin://pay',
      'wxp://foo',
      'javascript:alert(1)',
      '',
      'https://qr.alipay.com.bad.example'
    ]) {
      expect(alipayTarget(text), isNull);
    }
    expect(alipayTarget('https://pay.example/qr', method: '微信', resolved: true),
        isNull);
    for (final url in [
      'https://pay.ihezu.me/submit.php?qr=qr.alipay.com',
      'https://pay.example/qr',
      'https://qr.alipay.com@evil.example',
      'https://fakealipay.com',
      'alipays:foo',
    ]) {
      expect(alipayTarget(url, method: '支付宝'), isNull);
      expect(alipayTarget(url, method: 'Alipay', resolved: true), isNull);
    }
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'constant.dart';

class Preferences {
  static Preferences? _instance;
  Completer<SharedPreferences?> sharedPreferencesCompleter = Completer();

  Future<bool> get isInit async =>
      await sharedPreferencesCompleter.future != null;

  Preferences._internal() {
    SharedPreferences.getInstance()
        .then((value) => sharedPreferencesCompleter.complete(value))
        .onError((_, __) => sharedPreferencesCompleter.complete(null));
  }

  factory Preferences() {
    _instance ??= Preferences._internal();
    return _instance!;
  }

  Future<ClashConfig?> getClashConfig() async {
    final preferences = await sharedPreferencesCompleter.future;
    final clashConfigString = preferences?.getString(clashConfigKey);
    if (clashConfigString == null) return null;
    final clashConfigMap = json.decode(clashConfigString);
    return ClashConfig.fromJson(clashConfigMap);
  }

  Future<Config?> getConfig() async {
    final preferences = await sharedPreferencesCompleter.future;
    final configString = preferences?.getString(configKey);
    if (configString == null) return null;
    final configMap = json.decode(configString);
    return Config.compatibleFromJson(configMap);
  }

  Future<bool> saveConfig(Config config) async {
    final preferences = await sharedPreferencesCompleter.future;
    return await preferences?.setString(
          configKey,
          json.encode(config),
        ) ??
        false;
  }

  Future<Config> loadCloudConfig() async {
    final prefs = await sharedPreferencesCompleter.future;
    final saved = await getConfig() ?? Config(themeProps: defaultThemeProps);
    if (prefs == null) return saved;
    return migrateCloudPrivacy(prefs, saved, legacy: await getClashConfig());
  }

  clearPreferences() async {
    final sharedPreferencesIns = await sharedPreferencesCompleter.future;
    sharedPreferencesIns?.clear();
  }
}

final preferences = Preferences();

// Keep the marker behind both writes so an interrupted upgrade is retryable.
Future<Config> migrateCloudPrivacy(SharedPreferences prefs, Config saved,
    {ClashConfig? legacy}) async {
  const key = 'cloud3PrivacyMigrated';
  final migrated = prefs.getBool(key) == true;
  var config =
      legacy == null ? saved : saved.copyWith(patchClashConfig: legacy);
  if (migrated && legacy == null) return saved;
  if (!migrated) {
    config = config.copyWith.vpnProps(allowBypass: false);
    final dns = config.patchClashConfig.dns;
    const oldNames = [
      'https://doh.pub/dns-query',
      'https://dns.alidns.com/dns-query'
    ];
    const oldDns = Dns(
      respectRules: false,
      defaultNameserver: ['223.5.5.5'],
      nameserver: oldNames,
      proxyServerNameserver: ['https://doh.pub/dns-query'],
      nameserverPolicy: {
        'www.baidu.com': '114.114.114.114',
        '+.internal.crop.com': '10.0.0.1',
        'geosite:cn': 'https://doh.pub/dns-query',
      },
    );
    // Older partial JSON may have inherited some of the new defaults.
    if (!config.overrideDns &&
        (dns == oldDns ||
            dns == const Dns(nameserver: oldNames) ||
            dns ==
                const Dns(nameserver: ['https://dns.alidns.com/dns-query']))) {
      config = config.copyWith.patchClashConfig(dns: const Dns());
    }
  }
  if ((legacy != null || config != saved) &&
      !await prefs.setString(configKey, jsonEncode(config))) {
    return config;
  }
  if (legacy != null && !await prefs.remove(clashConfigKey)) return config;
  if (!migrated) await prefs.setBool(key, true);
  return config;
}

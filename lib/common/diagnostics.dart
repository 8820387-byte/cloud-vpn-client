import 'dart:io';

import '../enum/enum.dart';

enum ServiceTarget {
  chatgpt('ChatGPT', 'https://chatgpt.com'),
  claude('Claude', 'https://claude.ai'),
  gemini('Gemini', 'https://gemini.google.com'),
  youtube('YouTube', 'https://www.youtube.com/generate_204'),
  openai('OpenAI API', 'https://api.openai.com/v1/models');

  const ServiceTarget(this.label, this.url);
  final String label;
  final String url;
}

enum Outcome { good, uncertain, failed }

enum IPv6Check {
  reachable('发现 IPv6 出口，可能旁路', Outcome.failed),
  unavailable('未测到可达的 IPv6 出口', Outcome.good),
  timeout('请求超时，未测到 IPv6 出口', Outcome.uncertain),
  unknown('无法验证 IPv6，请重试', Outcome.uncertain),
  offline('未测到 IPv6，需连接后复查', Outcome.uncertain);

  const IPv6Check(this.label, this.outcome);
  final String label;
  final Outcome outcome;
}

class ServiceProbe {
  const ServiceProbe(this.target, this.ms, {this.code, this.timeout = false});
  final ServiceTarget target;
  final int ms;
  final int? code;
  final bool timeout;

  Outcome get outcome {
    final status = code;
    if (status == null || status >= 500) return Outcome.failed;
    final ok = switch (target) {
      ServiceTarget.youtube => status == 204,
      ServiceTarget.openai => status == 200 || status == 401,
      _ => status >= 200 && status < 300,
    };
    return ok ? Outcome.good : Outcome.uncertain;
  }

  String get summary {
    final message = switch (outcome) {
      Outcome.good => '可达',
      Outcome.uncertain => '受限或跳转 ($code)',
      Outcome.failed => timeout
          ? '超时'
          : code == null
              ? '无法连接'
              : '异常 ($code)',
    };
    return '$message · $ms ms';
  }
}

// Report data has no fields for profile, account, raw bodies or error strings.
class Diagnostics {
  Diagnostics(
      {required this.connected,
      required this.mode,
      required this.ipv6,
      required this.probes,
      this.ip,
      this.country});

  final bool connected;
  final Mode mode;
  final String? ip;
  final String? country;
  final IPv6Check ipv6;
  final List<ServiceProbe> probes;

  String get exit {
    final address = InternetAddress.tryParse(ip ?? '');
    if (address == null || address.type != InternetAddressType.IPv4) {
      return '未获取到地址与归属地';
    }
    final region = RegExp(r'^[a-zA-Z]{2}$').hasMatch(country ?? '')
        ? country!.toUpperCase()
        : '未知地区';
    return '${address.address} · $region';
  }

  String report(String version) {
    final safeVersion =
        RegExp(r'^\d+(?:\.\d+){1,3}(?:\+\d+)?$').hasMatch(version)
            ? version
            : '未知';
    final modeName = switch (mode) {
      Mode.rule => '极速模式',
      Mode.global => '安全模式',
      Mode.direct => '直连',
    };
    return [
      '版本 $safeVersion',
      '平台 ${Platform.operatingSystem}',
      '连接状态 ${connected ? "已连接" : "未连接"}',
      '模式 $modeName',
      '出口 $exit',
      'IPv6 ${ipv6.label}',
      for (final probe in probes) '${probe.target.label} ${probe.summary}',
    ].join('\n');
  }
}

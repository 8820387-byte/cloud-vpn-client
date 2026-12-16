// Run directly with the Dart SDK, even before Flutter packages are fetched.
// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import '../lib/clash/proxy_groups.dart';
import '../lib/common/ip_probe.dart';

void require(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  const types = ['Selector', 'Fallback', 'LoadBalance', 'URLTest'];
  const members = ['Auto', 'US', 'JP'];
  const proxies = {
    'AI': {
      'type': 'Fallback',
      'all': ['US']
    },
    'Auto': {
      'type': 'Fallback',
      'hidden': true,
      'all': ['JP', 'US']
    },
    'GLOBAL': {'type': 'Selector', 'now': 'US', 'all': members},
    'US': {'type': 'AnyTLS'},
    'JP': {'type': 'AnyTLS'},
    'Cloud': {'type': 'Selector', 'now': 'JP', 'all': members},
    'Domestic': {
      'type': 'Selector',
      'all': ['DIRECT', 'Cloud']
    },
    'DIRECT': {'type': 'Direct'},
  };
  final groups = decodeProxyGroups(proxies, types);
  final visible = groups
      .where((g) => g['name'] != 'GLOBAL' && g['hidden'] != true)
      .map((g) => g['name'])
      .toList();
  require(visible.join(',') == 'Cloud,AI,Domestic', 'Missing rule selectors');
  require(groups.first['name'] == 'GLOBAL', 'Global is not first');
  require(groups.first['now'] == 'US', 'Lost active core choice');
  require(groups.first['all'][0]['name'] == 'Auto', 'Lost nested selector');
  require(groups.first['all'].length == 3, 'Lost node list');
  require(
      decodeProxyGroups({
        'Cloud': {
          'type': 'Selector',
          'all': ['deleted']
        },
      }, types)
          .single['all']
          .isEmpty,
      'Missing GLOBAL or leaf broke parsing');
  const selectors = {
    'GLOBAL': members,
    'Cloud': members,
    'AI': ['US']
  };
  require(
      mirrorSelector('Cloud', 'US', selectors) == 'GLOBAL', 'Rule to global');
  require(
      mirrorSelector('GLOBAL', 'JP', selectors) == 'Cloud', 'Global to rule');
  require(mirrorSelector('AI', 'US', selectors) == null, 'Overwrote AI policy');
  require(
      mirrorSelector('GLOBAL', 'absent', selectors) == null, 'Missing node');
  require(
      mirrorSelector('GLOBAL', 'US', {
            ...selectors,
            'Cloud': ['US', 'JP'],
          }) ==
          null,
      'Independent selectors must remain independent');

  final value = await firstValidProbe<String>([
    () async => throw const FormatException(),
    () async => null,
    () async => 'valid',
  ]);
  require(value == 'valid', 'First valid result should win');
  require(
      await firstValidProbe<String>([
            () async => throw TimeoutException('source unavailable'),
            () async => null,
          ]) ==
          null,
      'All failed requests must finish');
  require(
      await firstValidProbe<String>([
            () => Completer<String?>().future,
          ], timeout: const Duration(milliseconds: 5)) ==
          null,
      'Probe timeout');
  stdout.writeln(
      'PASS: selector discovery, mirrored routes, independent policies, probe failure and timeout');
}

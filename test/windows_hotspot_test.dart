import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/windows_hotspot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WindowsHotspot validates SSID UTF-8 bytes and WPA2 password bounds', () {
    expect(WindowsHotspot.validateCredentials('YueLian-WiFi', 'pass1234'), isNull);
    expect(WindowsHotspot.validateCredentials('跃连热点', 'abcd1234'), isNull);
    expect(WindowsHotspot.validateCredentials('', 'pass1234'), isNotNull);
    // 11 个汉字 = 33 字节 > 32 字节上限
    expect(
      WindowsHotspot.validateCredentials('一二三四五六七八九十甲', 'pass1234'),
      isNotNull,
    );
    expect(WindowsHotspot.validateCredentials('YueLian', 'short77'), isNotNull);
    expect(
      WindowsHotspot.validateCredentials('YueLian', 'a' * 64),
      isNotNull,
    );
  });

  test('WindowsHotspot generates safe passwords and escapes Wi-Fi QR payloads',
      () {
    final pwd = WindowsHotspot.generatePassword();
    expect(pwd.length, 8);
    expect(WindowsHotspot.validateCredentials('YueLian-WiFi', pwd), isNull);

    final qr = WindowsHotspot.buildWifiQr('Yue;Lian:1', r'p\a"s,s;12');
    expect(qr, r'WIFI:T:WPA;S:Yue\;Lian\:1;P:p\\a\"s\,s\;12;;');
  });

  test('WindowsHotspot encodes UTF-16LE Base64 PowerShell commands cleanly', () {
    final enc = WindowsHotspot.encodePowerShell('OK');
    expect(base64.decode(enc), [0x4F, 0x00, 0x4B, 0x00]);
  });

  test('the status poll never changes the hotspot', () {
    for (final verb in ['StopTethering', 'StartTethering', 'ConfigureAccess']) {
      expect(WindowsHotspot.probeScript, isNot(contains(verb)));
    }
  });

  test('names and passwords cannot leave their PowerShell string', () {
    const name = "a’; calc; ‘";
    final script = WindowsHotspot.buildStartScript(name, "p'1234567");
    expect(script, isNot(contains('calc')));
    expect(script, isNot(contains("p'1234567")));
    expect(script, contains(base64.encode(utf8.encode(name))));
    expect(WindowsHotspot.buildStopScript(null, null),
        isNot(contains('ConfigureAccess')));
  });

  test('restoring sharing only accepts well-formed saved entries', () {
    const id = '{01234567-89ab-cdef-0123-456789abcdef}';
    final script =
        WindowsHotspot.buildIcsDisableScript("$id,0;bad';calc;$id,7");
    expect(script, contains("\$back = '$id,0'"));
    expect(script, isNot(contains('calc')));
  });

  test('every generated script is valid PowerShell', () async {
    final scripts = [
      WindowsHotspot.probeScript,
      WindowsHotspot.buildStartScript('跃连’热点', 'pass1234'),
      WindowsHotspot.buildStopScript('旧热点', 'pass1234'),
      WindowsHotspot.wrapIcsScript(WindowsHotspot.icsEnableScript, r'C:\a b\x'),
      WindowsHotspot.wrapIcsScript(
          WindowsHotspot.buildIcsDisableScript(''), r'C:\a b\x'),
    ];
    // Parse only; nothing here is executed.
    final check = scripts
        .map((s) =>
            '\$e=\$null;[void][Management.Automation.Language.Parser]::ParseInput([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(\'${base64.encode(utf8.encode(s))}\')),[ref]\$null,[ref]\$e);\$e.Count')
        .join('\n');
    final file = File('${Directory.systemTemp.path}/yl_parse_$pid.ps1');
    await file.writeAsString(check);
    addTearDown(() => file.delete());
    final r = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      file.path
    ]);
    expect(r.stdout.toString().trim().split(RegExp(r'\s+')),
        List.filled(scripts.length, '0'),
        reason: r.stderr.toString());
    // ShellExecute accepts about 32k characters.
    for (final s in scripts) {
      expect(WindowsHotspot.encodePowerShell(s).length, lessThan(30000));
    }
  }, skip: !Platform.isWindows);
}

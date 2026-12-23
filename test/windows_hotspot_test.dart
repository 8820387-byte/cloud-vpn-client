import 'dart:convert';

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
}

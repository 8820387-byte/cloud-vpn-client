import 'package:fl_clash/common/trusted_wifi.dart';
import 'package:fl_clash/views/access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only pair-bound unlocked shared VPN can pause on arrival', () {
    for (int flags = 0; flags < 128; flags++) {
      bool bit(int n) => (flags & (1 << n)) != 0;
      final result = wifiDecision(
          paired: bit(0),
          matching: bit(1),
          running: bit(2),
          pausedByRule: bit(3),
          lockedOrUnknown: bit(4),
          dedicated: bit(5),
          busy: bit(6));
      if (flags == 7) {
        expect(result, WifiDecision.pause);
      } else {
        expect(result, isNot(WifiDecision.pause));
      }
      if (result == WifiDecision.resume) {
        expect(bit(3) && !bit(2) && !bit(6), true);
        expect(!bit(0) || !bit(1) || bit(5), true);
      }
      if (flags == 9) expect(result, WifiDecision.resume);
    }
  });
  test(
      'presets append installed applications only and never clear custom choices',
      () {
    final preset = appPresets['AI 工具']!;
    expect(mergeAppPreset(['chosen'], ['com.openai.chatgpt', 'other'], preset),
        ['chosen', 'com.openai.chatgpt']);
    expect(mergeAppPreset(['chosen'], ['other'], preset), ['chosen']);
    expect(
        mergeAppPreset(['com.openai.chatgpt'], ['com.openai.chatgpt'], preset),
        ['com.openai.chatgpt']);
  });
}

import 'package:fl_clash/views/access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

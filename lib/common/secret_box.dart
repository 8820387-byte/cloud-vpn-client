import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

/// 用操作系统自带的能力加密本机保存的密码。
///
/// 密文只能由同一台设备上的同一个用户解开：Windows 用 DPAPI，Android 用
/// Keystore，macOS 存进钥匙串。换设备、重装系统后解不开，用户重新输入即可。
abstract class SecretBox {
  const SecretBox();

  static SecretBox platform() {
    if (Platform.isWindows) return const DpapiBox();
    if (Platform.isAndroid) return const ChannelBox(MethodChannel('app'));
    if (Platform.isMacOS) return const ChannelBox(MethodChannel('cloud/secrets'));
    return const NoSecretBox();
  }

  /// 返回可以写进普通配置的密文。系统不支持时返回 null，临时出错时抛异常。
  Future<String?> seal(String value);

  /// 解不开时返回 null。
  Future<String?> open(String sealed);

  /// 清掉系统里跟着密文一起保存的内容。
  Future<void> forget() async {}
}

class NoSecretBox extends SecretBox {
  const NoSecretBox();
  @override
  Future<String?> seal(String value) async => null;
  @override
  Future<String?> open(String sealed) async => null;
}

class ChannelBox extends SecretBox {
  const ChannelBox(this._channel);
  final MethodChannel _channel;
  static const _wait = Duration(seconds: 4);

  @override
  Future<String?> seal(String value) =>
      _channel.invokeMethod<String>('sealSecret', value).timeout(_wait);

  @override
  Future<String?> open(String sealed) async {
    try {
      return await _channel
          .invokeMethod<String>('openSecret', sealed)
          .timeout(_wait);
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> forget() async {
    try {
      await _channel.invokeMethod<void>('forgetSecret').timeout(_wait);
    } on Exception {
      // 密文已从配置里删除，剩下的系统条目没有入口能读到。
    }
  }
}

class DpapiBox extends SecretBox {
  const DpapiBox();
  static const _tag = 'dpapi1:';
  static const _noUi = 0x1; // CRYPTPROTECT_UI_FORBIDDEN
  static final _entropy = utf8.encode('me.ihezu.cloud/saved-password');

  @override
  Future<String?> seal(String value) async {
    final out = _run(utf8.encode(value), encrypt: true);
    if (out == null) throw const FileSystemException('DPAPI unavailable');
    return _tag + base64Encode(out);
  }

  @override
  Future<String?> open(String sealed) async {
    if (!sealed.startsWith(_tag)) return null;
    try {
      final out =
          _run(base64Decode(sealed.substring(_tag.length)), encrypt: false);
      return out == null ? null : utf8.decode(out);
    } on FormatException {
      return null;
    }
  }

  static Uint8List? _run(List<int> data, {required bool encrypt}) =>
      using((arena) {
        Pointer<CRYPT_INTEGER_BLOB> blob(List<int> bytes) {
          final buffer = arena<Uint8>(bytes.length + 1);
          buffer.asTypedList(bytes.length).setAll(0, bytes);
          return arena<CRYPT_INTEGER_BLOB>()
            ..ref.cbData = bytes.length
            ..ref.pbData = buffer;
        }

        final input = blob(data);
        final entropy = blob(_entropy);
        final output = arena<CRYPT_INTEGER_BLOB>();
        final ok = encrypt
            ? CryptProtectData(input, nullptr, entropy, nullptr, nullptr, _noUi, output)
            : CryptUnprotectData(input, nullptr, entropy, nullptr, nullptr, _noUi, output);
        final plain = encrypt ? input : output;
        try {
          if (ok == 0) return null;
          return Uint8List.fromList(output.ref.pbData.asTypedList(output.ref.cbData));
        } finally {
          if (plain.ref.pbData != nullptr) {
            plain.ref.pbData.asTypedList(plain.ref.cbData).fillRange(0, plain.ref.cbData, 0);
          }
          if (output.ref.pbData != nullptr) LocalFree(output.ref.pbData.cast());
        }
      });
}

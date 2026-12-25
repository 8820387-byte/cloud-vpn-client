/// 把内部异常变成可以直接给用户看的中文提示。
library;

import 'dart:async';
import 'dart:io';

final _wrapper = RegExp(
    r"(?:Instance of '[^']*'|\b_?[A-Za-z]*(?:Exception|Error|Failure)\b(?:\(\s*-?\d*\s*\))?(?:\s*\[[^\]]*\])?)\s*:?\s*");
final _coded = RegExp(r'\b[A-Za-z]*Exception\(([A-Z][A-Z0-9_]*): (.*?)\)(?=\s|$)', dotAll: true);
final _chinese = RegExp(r'[\u4e00-\u9fff]');
final _internal = RegExp(
    r'https?://|xboard|flclash|\bdio\b|errno|stack ?trace|\bnull\b|type .* is not|package:|\.dart|[{}<>]',
    caseSensitive: false);

/// [fallback] 用于没有可读原因的情况，不要在里面带句号以外的技术信息。
String errorText(Object? error, {String fallback = '操作失败，请稍后重试'}) {
  if (error == null) return fallback;
  if (error is TimeoutException) return '连接超时，请稍后重试';
  if (error is HandshakeException || error is TlsException) return '安全连接失败，请检查系统时间或更换网络';
  if (error is SocketException || error is HttpException) return '网络连接失败，请检查网络后重试';

  final raw = error is UnimplementedError ? (error.message ?? '') : '$error';
  final low = raw.toLowerCase();
  // 登录库会把底层异常拼进文字里，这里按内容识别。
  if (RegExp(r'timed? ?out|timeout').hasMatch(low)) return '连接超时，请稍后重试';
  if (RegExp(r'handshake|certificate').hasMatch(low)) return '安全连接失败，请检查系统时间或更换网络';
  if (RegExp(r'socketexception|connection (?:error|refused|reset|closed|failed)|failed host lookup|network is unreachable|clientexception')
      .hasMatch(low)) {
    return '网络连接失败，请检查网络后重试';
  }

  var text = raw.replaceAllMapped(_coded, (m) => m[2]!);
  text = text.split(RegExp(r'\n\s*(?:Details|Original|Status|URL|Operation|Key|Field|Config|Type|Timeout|Source)\b')).first;
  text = text.replaceAll(_wrapper, '').replaceAll(RegExp(r'\s+'), ' ').trim();
  text = text.replaceAll(RegExp(r'^[:：,，\s]+|[:：\s]+$'), '');
  if (text.isEmpty || text.length > 160 || _internal.hasMatch(text)) return fallback;
  // 后台的英文原因也保留，例如 "Incorrect email or password"。
  if (!_chinese.hasMatch(text) && !RegExp(r'^[A-Z][A-Za-z ,.\-]+$').hasMatch(text)) return fallback;
  return text;
}

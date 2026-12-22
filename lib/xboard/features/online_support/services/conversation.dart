import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import '../../shared/customer_api.dart';
import 'ticket_service.dart';

final _tag = RegExp(r'\[图片 [0-9a-f]{24}\]$');

extension DisplayMessage on SupportMessage {
  bool get hasPhotos => id != null && _tag.hasMatch(body.trimRight());
  String get text => body.trimRight().replaceFirst(_tag, '').trimRight();
}

class Conversation {
  final CustomerApi api;
  late final TicketService _tickets = TicketService(
    get: api.request,
    post: api.request,
  );
  Conversation(this.api);
  void dispose() => api.dispose();

  Future<List<SupportTicket>> list() => _tickets.list();
  Future<SupportTicket> detail(int id) => _tickets.detail(id);

  Future<void> send(
    SupportTicket? active,
    String text,
    String subject,
    List<Uint8List> images,
    String request,
  ) async {
    final id = active?.id ?? 0;
    if ((active != null && !active.canReply) ||
        (text.trim().isEmpty && images.isEmpty) ||
        text.runes.length > 3000 ||
        images.length > 3) {
      throw const FormatException();
    }
    if (images.isEmpty) {
      if (active == null) {
        await _tickets.create(subject, text, 1);
      } else {
        await _tickets.reply(active, text);
      }
    } else {
      final response = await api.request('/api/cloud-desk/send', {
        'id': id,
        'role': 'user',
        'message': text.trim(),
        'request': request,
        if (id == 0) ...{'subject': subject, 'level': 1},
        'images': images.map(base64Encode).toList(),
      });
      final result = response['data']?['id'];
      if (result is! int || result <= 0 || (id != 0 && id != result)) {
        throw const FormatException();
      }
    }
  }

  Future<List<Uint8List>> photos(int thread, int message) async {
    final response = await api.request('/api/cloud-desk/read', {
      'role': 'user',
      'id': thread,
      'mid': message,
    });
    final files = response['data']?['images'];
    if (files is! List || files.isEmpty || files.length > 3) {
      throw const FormatException();
    }
    return files.map((v) {
      if (v is! String || v.length > 2800000) throw const FormatException();
      return base64Decode(v);
    }).toList();
  }
}

const _maxBytes = 1152 * 1024;

Future<Uint8List?> pickScreenshot() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.image,
    allowMultiple: false,
  );
  if (result == null || result.files.isEmpty) return null;
  final item = result.files.single;
  if (item.path == null || item.size > 18 * 1024 * 1024) {
    throw const FormatException();
  }
  final file = File(item.path!);
  if (await file.length() > 18 * 1024 * 1024) throw const FormatException();
  return sanitizeScreenshot(await file.readAsBytes());
}

/// Strip the filename, metadata and animation. Flatten transparency onto white.
Future<Uint8List> sanitizeScreenshot(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > 18 * 1024 * 1024) {
    throw const FormatException();
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final desc = await ui.ImageDescriptor.encoded(buffer);
    try {
      final w = desc.width, h = desc.height;
      if (min(w, h) < 1 || max(w, h) > 16000 || w * h > 40000000) {
        throw const FormatException();
      }
      final scale = min(1.0, 1800 / max(w, h));
      final codec = await desc.instantiateCodec(
        targetWidth: max(1, (w * scale).round()),
        targetHeight: max(1, (h * scale).round()),
      );
      try {
        final frame = (await codec.getNextFrame()).image;
        try {
          // 扩充缩放轮次，确保手机实拍高复杂度照片转无损 PNG 也能稳定压到 _maxBytes 以内
          for (var i = 0; i < 9; i++) {
            final factor = pow(.75, i).toDouble();
            final width = max(1, (frame.width * factor).round()),
                height = max(1, (frame.height * factor).round());
            final recorder = ui.PictureRecorder();
            final canvas = ui.Canvas(recorder);
            canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
            canvas.drawImageRect(
              frame,
              ui.Rect.fromLTWH(
                0,
                0,
                frame.width.toDouble(),
                frame.height.toDouble(),
              ),
              ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
              ui.Paint()..filterQuality = ui.FilterQuality.medium,
            );
            final picture = recorder.endRecording();
            final ui.Image raster;
            try {
              raster = await picture.toImage(width, height);
            } finally {
              picture.dispose();
            }
            try {
              final data = await raster.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data != null && data.lengthInBytes <= _maxBytes) {
                return data.buffer.asUint8List(
                  data.offsetInBytes,
                  data.lengthInBytes,
                );
              }
            } finally {
              raster.dispose();
            }
          }
          throw const FormatException();
        } finally {
          frame.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      desc.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

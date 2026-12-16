import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/checkout_options.dart';

/// No browser launch or clipboard write occurs when this widget is displayed.
class CheckoutCode extends StatelessWidget {
  final String? qrText;
  final String? qrImage;
  final String? payUrl;
  const CheckoutCode({super.key, this.qrText, this.qrImage, this.payUrl});

  Future<void> _copy(BuildContext context, String link) async {
    var result = '已复制支付链接，请勿转发';
    try {
      await Clipboard.setData(ClipboardData(text: link));
    } catch (_) {
      result = '复制失败，请重试';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = secureLink(payUrl);
    final image = secureLink(qrImage);
    final text = qrText?.trim() ?? '';
    final payload = text.isNotEmpty && validQrPayload(text) ? text : null;
    const failure = Text('无法显示支付码，请检查订单或重新获取。');
    Widget renderCode(String? data) => data == null
        ? failure
        : QrImageView(
            data: data,
            backgroundColor: Colors.white,
            padding: const EdgeInsets.all(14),
            errorStateBuilder: (_, __) => failure,
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (payload != null || image != null || link != null)
          Container(
            constraints: const BoxConstraints(maxWidth: 236),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(12)),
            child: AspectRatio(
              aspectRatio: 1,
              child: DefaultTextStyle(
                style: const TextStyle(color: Colors.black87),
                child: payload != null || image == null
                    ? renderCode(payload ?? link)
                    : Image.network(
                        image,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => renderCode(link),
                      ),
              ),
            ),
          )
        else
          failure,
        if (link != null)
          TextButton.icon(
            icon: const Icon(Icons.content_copy_outlined, size: 17),
            onPressed: () => _copy(context, link),
            label: const Text('复制支付链接'),
          ),
      ],
    );
  }
}

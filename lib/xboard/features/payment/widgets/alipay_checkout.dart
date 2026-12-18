import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/checkout_options.dart';
import 'checkout_code.dart';

class AlipayCheckout extends StatefulWidget {
  const AlipayCheckout(
      {super.key,
      this.qrText,
      this.qrImage,
      this.payUrl,
      this.method,
      this.autoOpen = true});
  final String? qrText, qrImage, payUrl, method;
  final bool autoOpen;

  @override
  State<AlipayCheckout> createState() => _AlipayCheckoutState();
}

class _AlipayCheckoutState extends State<AlipayCheckout> {
  bool _opening = false;
  bool _failed = false;
  late final Uri? _target = defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS
      ? alipayTarget(widget.qrText, method: widget.method) ??
          alipayTarget(widget.payUrl, method: widget.method)
      : null;
  late final Uri? _browser =
      isCloudGateway(widget.payUrl ?? '') ? Uri.parse(widget.payUrl!) : null;

  @override
  void initState() {
    super.initState();
    // Rebuilds and lifecycle resumes never schedule another launch.
    if (!widget.autoOpen || _target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) _open();
    });
  }

  Future<void> _open() async {
    final target = _target ?? _browser;
    if (target == null || _opening) return;
    setState(() => _opening = true);
    bool opened = false;
    try {
      opened = await launchUrl(target, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    } finally {
      if (mounted) {
        setState(() {
          _failed = !opened;
          _opening = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = CheckoutCode(
        qrText: widget.qrText, qrImage: widget.qrImage, payUrl: widget.payUrl);
    if (_target == null) {
      return Column(children: [
        if (_browser != null)
          FilledButton.icon(
            onPressed: _opening ? null : _open,
            icon: const Icon(Icons.open_in_browser),
            label: const Text('在浏览器中打开支付页'),
          ),
        if (_failed) const Text('无法打开浏览器，请扫码支付或复制支付链接。'),
        Text('请使用${widget.method ?? "支付应用"}扫码，核对收款方和金额'),
        const SizedBox(height: 10),
        code,
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: const Color(0xff0968dd),
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 50)),
          onPressed: _opening ? null : _open,
          child: const Text('立即打开支付宝 App 支付')),
      if (_failed) const Text('无法打开支付宝，请检查是否已安装，或展开二维码扫码支付。'),
      ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('二维码扫码支付'),
          children: [code]),
    ]);
  }
}

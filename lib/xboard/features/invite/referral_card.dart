import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../sessions/session_service.dart';
import '../shared/widgets/cloud_glass.dart';
import 'widgets/qr_code_widget.dart';

class ReferralSummary {
  final int signups, earned, pending, rate, available;
  final String? link;
  const ReferralSummary(this.signups, this.earned, this.pending, this.rate,
      this.available, this.link);

  factory ReferralSummary.parse(Object? data) {
    const bad = FormatException('邀请数据格式不正确');
    if (data is! Map || data['codes'] is! List || data['stat'] is! List) {
      throw bad;
    }
    final stats = data['stat'] as List;
    if (stats.length < 5 ||
        stats.take(5).any((v) => v is! int || v < 0) ||
        stats[3] > 100) {
      throw bad;
    }
    String? link;
    for (final entry in data['codes'] as List) {
      if (entry is! Map || (entry['status'] != false && entry['status'] != 0)) {
        continue;
      }
      final code = entry['code'];
      if (code is String && RegExp(r'^[a-zA-Z0-9_-]{4,64}$').hasMatch(code)) {
        link = 'https://cloud.ihezu.me/#/register?code=$code';
        break;
      }
    }
    // XBoard returns people, lifetime cents, pending cents, percent, available cents.
    return ReferralSummary(
        stats[0], stats[1], stats[2], stats[3], stats[4], link);
  }
  static String money(int cents) =>
      "¥${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}";
}

class ReferralCard extends StatefulWidget {
  const ReferralCard({super.key});
  @override
  State<ReferralCard> createState() => ReferralCardState();
}

class ReferralCardState extends State<ReferralCard> {
  final _api = SessionService();
  ReferralSummary? _summary;
  bool _busy = false, _opened = false;
  String? _error;

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  Future<void> refresh({bool create = false}) async {
    if (_busy ||
        !_opened ||
        (create && (_summary == null || _summary!.link != null))) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var result = ReferralSummary.parse(await _api.inviteInfo());
      if (create && result.link == null && mounted) {
        await _api.createInvite();
        result = ReferralSummary.parse(await _api.inviteInfo());
        if (result.link == null) throw const FormatException();
      }
      if (mounted) setState(() => _summary = result);
    } catch (_) {
      if (mounted) {
        setState(() {
          _summary = null;
          _error = create ? '暂时无法确认链接是否生成，请先刷新。' : '邀请信息暂时无法加载，请刷新后重试。';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String url) async {
    try {
      final current = ReferralSummary.parse(await _api.inviteInfo());
      if (!mounted) return;
      if (current.link != url) {
        setState(() => _summary = current);
        _notice('邀请链接有更新，请重新复制。');
        return;
      }
      await Clipboard.setData(ClipboardData(text: url));
      _notice('邀请链接已复制');
    } catch (_) {
      _notice('无法确认当前邀请链接，请刷新后再试。');
    }
  }

  void _notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _manage() async {
    try {
      if (await launchUrl(Uri.parse('https://cloud.ihezu.me/#/invite'),
          mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
    _notice('请在跃连 VPN 官网打开邀请详情。');
  }

  @override
  Widget build(BuildContext context) {
    final data = _summary;
    return CloudGlassCard(
        child: ExpansionTile(
      onExpansionChanged: (value) {
        _opened = value;
        if (value) refresh();
      },
      shape: const Border(),
      collapsedShape: const Border(),
      leading: const Icon(Icons.card_giftcard_rounded),
      title: const Text('邀请好友，首单有奖',
          style: TextStyle(fontWeight: FontWeight.w700)),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        if (_busy)
          const LinearProgressIndicator()
        else if (_error != null) ...[
          Text(_error!),
          TextButton(onPressed: () => refresh(), child: const Text('刷新')),
        ] else if (data != null)
          ReferralDetails(
              summary: data,
              onCreate: () => refresh(create: true),
              onCopy: _copy,
              onManage: _manage)
      ],
    ));
  }
}

class ReferralDetails extends StatelessWidget {
  final ReferralSummary summary;
  final VoidCallback onCreate, onManage;
  final ValueChanged<String> onCopy;
  const ReferralDetails(
      {super.key,
      required this.summary,
      required this.onCreate,
      required this.onCopy,
      required this.onManage});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context);
    final data = summary;
    final url = data.link;
    Widget metric(String label, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 6),
          Flexible(
              child: Text(text,
                  style: style.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold))),
        ]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('好友通过你的链接注册，首次付费下单并开通后，你可获得订单金额 ${data.rate}% 的佣金。一般在订单完成约 3 天后结算。',
          style: style.textTheme.bodyMedium?.copyWith(height: 1.55)),
      const SizedBox(height: 12),
      metric('已邀请', '${data.signups} 人'),
      metric('累计到账', ReferralSummary.money(data.earned)),
      metric('待结算', ReferralSummary.money(data.pending)),
      metric('可用佣金', ReferralSummary.money(data.available)),
      const SizedBox(height: 12),
      if (url != null) ...[
        Center(child: QrCodeWidget(data: url, size: 154)),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: () => onCopy(url),
            icon: const Icon(Icons.link),
            label: const Text('复制邀请链接')),
      ] else
        FilledButton(onPressed: onCreate, child: const Text('生成邀请链接')),
      TextButton(onPressed: onManage, child: const Text('在官网查看明细与划转')),
    ]);
  }
}

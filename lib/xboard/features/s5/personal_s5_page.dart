import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/controller.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers/xboard_user_provider.dart';

class PersonalS5Page extends ConsumerWidget {
  const PersonalS5Page({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final quota = profile?.subscriptionInfo;
    final authenticated =
        ref.watch(xboardUserProvider.select((s) => s.isAuthenticated));
    final left = quota == null
        ? null
        : (quota.total - quota.upload - quota.download)
            .clamp(0, quota.total.abs());
    return PersonalS5Form(
        key: ValueKey(profile?.id),
        remaining: left == null
            ? '请先刷新订阅'
            : '${(left / 1073741824).toStringAsFixed(2)} GB',
        start: (ip, port, user, password, tls, udp) async {
          if (!authenticated || profile == null) {
            throw const S5Issue('请先登录并刷新套餐。');
          }
          final session = PersonalS5.create(
              id: profile.id,
              source: profile.url,
              ip: ip,
              port: port,
              user: user,
              password: password,
              tls: tls,
              udp: udp);
          await globalState.appController.startPersonalS5(session);
        },
        stop: () => globalState.appController.stopPersonalS5());
  }
}

class PersonalS5Form extends StatefulWidget {
  final String remaining;
  final Future<void> Function(String, String, String, String, bool, bool) start;
  final Future<void> Function() stop;
  const PersonalS5Form(
      {super.key,
      required this.remaining,
      required this.start,
      required this.stop});
  @override
  State<PersonalS5Form> createState() => _PersonalS5FormState();
}

class _PersonalS5FormState extends State<PersonalS5Form> {
  final _fields = List.generate(4, (_) => TextEditingController());
  bool _busy = false, _tls = true, _udp = false, _consent = false;
  String? _message;
  void _clear() {
    for (final field in _fields) {
      field.clear();
    }
    _consent = false;
  }

  @override
  void dispose() {
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _run(bool stop) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (stop) {
        await widget.stop();
      } else {
        await widget.start(_fields[0].text, _fields[1].text, _fields[2].text,
            _fields[3].text, _tls, _udp);
      }
      if (mounted) _clear();
    } on S5Issue catch (e) {
      _message = e.message;
    } catch (_) {
      _message = stop ? '断开未完成，请检查连接状态。' : '检测失败，请检查 S5 信息和套餐。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget field(int index, String label, {String? hint}) {
    return TextField(
        controller: _fields[index],
        enabled: !_busy,
        obscureText: index == 3,
        enableSuggestions: false,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        autofillHints: null,
        keyboardType: index == 0
            ? const TextInputType.numberWithOptions(decimal: true)
            : index == 1
                ? TextInputType.number
                : TextInputType.visiblePassword,
        textInputAction:
            index == 3 ? TextInputAction.done : TextInputAction.next,
        decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Scaffold(
        appBar: AppBar(title: const Text('自带 S5 加速')),
        body: SafeArea(
            child: ValueListenableBuilder<bool>(
                valueListenable: PersonalS5.active,
                builder: (context, active, _) => Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 580),
                        child: ListView(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                            children: [
                              DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: c.primaryContainer,
                                      borderRadius: BorderRadius.circular(20)),
                                  child: Padding(
                                      padding: const EdgeInsets.all(18),
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(children: [
                                              Icon(
                                                  active
                                                      ? Icons
                                                          .verified_user_rounded
                                                      : Icons.speed_rounded,
                                                  color: c.onPrimaryContainer),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                  child: Text(
                                                      _busy
                                                          ? '正在处理连接…'
                                                          : active
                                                              ? '正在加速 · 仅本机'
                                                              : '自动选择更快的入口',
                                                      style: theme
                                                          .textTheme.titleMedium
                                                          ?.copyWith(
                                                              color: c
                                                                  .onPrimaryContainer,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700)))
                                            ]),
                                            const SizedBox(height: 10),
                                            Text('套餐剩余 ${widget.remaining}',
                                                style: theme
                                                    .textTheme.titleLarge
                                                    ?.copyWith(
                                                        color: c
                                                            .onPrimaryContainer)),
                                            const SizedBox(height: 6),
                                            Text(
                                                '测速和转发都使用现有套餐流量，不另扣余额。用量以套餐账单为准。',
                                                style: TextStyle(
                                                    color:
                                                        c.onPrimaryContainer))
                                          ]))),
                              const SizedBox(height: 20),
                              if (!active) ...[
                                Text('我的 SOCKS5 代理',
                                    style: theme.textTheme.titleMedium),
                                const SizedBox(height: 6),
                                const Text(
                                    '请先断开当前连接。加速期间，Cloud 接管的流量只走你的 S5。入口可自动切换，出口不变。'),
                                const SizedBox(height: 18),
                                Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                          flex: 2, child: field(0, '公网 IPv4')),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          child: field(1, '端口', hint: '1080'))
                                    ]),
                                const SizedBox(height: 14),
                                field(2, '用户名（可选）'),
                                const SizedBox(height: 14),
                                field(3, '密码（可选）'),
                                SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('S5 端使用 TLS'),
                                    subtitle:
                                        const Text('需要服务商支持，并提供匹配 IP 的证书。'),
                                    value: _tls,
                                    onChanged: _busy
                                        ? null
                                        : (v) => setState(() {
                                              _tls = v;
                                              _consent = false;
                                            })),
                                if (!_tls)
                                  Text(
                                      '普通 SOCKS5 在 Cloud 入口到 S5 的链路上传输明文账号和密码，请确认信任该网络。',
                                      style: TextStyle(color: c.error)),
                                SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('转发 UDP'),
                                    subtitle: const Text(
                                        '游戏或语音可能需要，须由 S5 支持。关闭后阻止 UDP。'),
                                    value: _udp,
                                    onChanged: _busy
                                        ? null
                                        : (v) => setState(() => _udp = v)),
                                CheckboxListTile(
                                    value: _consent,
                                    contentPadding: EdgeInsets.zero,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    title: const Text('我有权使用此 S5，同意从现有套餐扣除流量。'),
                                    onChanged: _busy
                                        ? null
                                        : (v) => setState(
                                            () => _consent = v ?? false))
                              ] else if (!_busy) ...[
                                const Text(
                                    '正在通过 Cloud 连接你的 S5。断开后恢复原订阅，下一次加速需重新填写。'),
                                const SizedBox(height: 14)
                              ],
                              if (_message != null)
                                Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: Semantics(
                                        liveRegion: true,
                                        child: Text(_message!,
                                            style: TextStyle(color: c.error)))),
                              FilledButton.icon(
                                  onPressed: _busy || !active && !_consent
                                      ? null
                                      : () => _run(active),
                                  icon: _busy
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2))
                                      : Icon(active
                                          ? Icons.stop_rounded
                                          : Icons.bolt_rounded),
                                  label: Text(_busy
                                      ? '请稍候…'
                                      : active
                                          ? '断开并清除'
                                          : '检测并加速')),
                              const SizedBox(height: 12),
                              Text('凭据仅在本次连接使用，不写入订阅，不加入共享节点。',
                                  style: theme.textTheme.bodySmall,
                                  textAlign: TextAlign.center),
                            ]))))));
  }
}

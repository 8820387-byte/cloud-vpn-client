import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/controller.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers/xboard_user_provider.dart';

class PersonalS5Page extends ConsumerWidget {
  const PersonalS5Page({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final quota = profile?.subscriptionInfo;
    final authenticated = ref.watch(
      xboardUserProvider.select((s) => s.isAuthenticated),
    );
    final left = quota == null
        ? null
        : (quota.total - quota.upload - quota.download).clamp(
            0,
            quota.total.abs(),
          );
    return PersonalS5Form(
      key: ValueKey(profile?.id),
      remaining: left == null
          ? '请先刷新订阅'
          : '${(left / 1073741824).toStringAsFixed(2)} GB',
      start: (ip, port, user, password, tls, udp, approvePlain) async {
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
          udp: udp,
        );
        await globalState.appController.startPersonalS5(session, approvePlain);
      },
      stop: () => globalState.appController.stopPersonalS5(),
    );
  }
}

class PersonalS5Form extends StatefulWidget {
  final String remaining;
  final Future<void> Function(
    String,
    String,
    String,
    String,
    bool?,
    bool,
    Future<bool> Function(),
  ) start;
  final Future<void> Function() stop;
  const PersonalS5Form({
    super.key,
    required this.remaining,
    required this.start,
    required this.stop,
  });
  @override
  State<PersonalS5Form> createState() => _PersonalS5FormState();
}

class _PersonalS5FormState extends State<PersonalS5Form> {
  final _fields = List.generate(4, (_) => TextEditingController());
  bool _busy = false, _udp = false, _consent = false;
  bool? _tls;
  String? _notice;
  String? _message;
  void _clear() {
    for (final field in _fields) {
      field.clear();
    }
    _consent = false;
    _tls = null;
    _udp = false;
    _notice = null;
  }

  Future<bool> _approvePlain() async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('检测到普通 SOCKS5'),
            content: const Text(
              'Cloud 入口到代理之间没有 TLS 加密，账号和密码可能被读取。请确认你信任这段网络和服务商。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('确认连接'),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _import(String raw) {
    if (!mounted || _busy || PersonalS5.active.value) return;
    try {
      final data = S5Import.parse(raw);
      setState(() {
        _clear();
        _fields[0].text = data.host;
        _fields[1].text = data.port;
        _fields[2].text = data.user;
        _fields[3].text = data.password;
        _tls = data.tls;
        _message = null;
        _notice = data.tls == null
            ? '已导入，连接时将自动识别协议。'
            : data.tls!
                ? '已识别为 SOCKS5 over TLS。'
                : '已识别为普通 SOCKS5。';
      });
    } on S5Issue catch (e) {
      setState(() {
        _message = e.message;
        _notice = null;
        _consent = false;
      });
    }
  }

  Future<void> _paste() async {
    FocusScope.of(context).unfocus();
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      _import(clip?.text ?? '');
    } catch (_) {
      if (mounted) setState(() => _message = '剪贴板不可用，请直接粘贴到地址栏。');
    }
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
        await widget.start(
          _fields[0].text,
          _fields[1].text,
          _fields[2].text,
          _fields[3].text,
          _tls,
          _udp,
          _approvePlain,
        );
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
      onChanged: (value) {
        if (index == 0 &&
            (value.contains(':') || value.trim().contains(RegExp(r'\s')))) {
          _fields[0].clear();
          _import(value);
          return;
        }
        if (_message != null || _notice != null || _consent) {
          setState(() {
            _message = null;
            _notice = null;
            _consent = false;
          });
        }
      },
      obscureText: index == 3,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      keyboardType: index == 0
          ? TextInputType.url
          : index == 1
              ? TextInputType.number
              : TextInputType.visiblePassword,
      textInputAction: index == 3 ? TextInputAction.done : TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
    );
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
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                active
                                    ? Icons.verified_user_rounded
                                    : Icons.speed_rounded,
                                color: c.onPrimaryContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _busy
                                      ? '正在处理连接…'
                                      : active
                                          ? '正在加速 · 仅本机'
                                          : '自动选择更快的入口',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: c.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '套餐剩余 ${widget.remaining}',
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: c.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '测速和转发都使用现有套餐流量，不另扣余额。用量以套餐账单为准。',
                            style: TextStyle(color: c.onPrimaryContainer),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!active) ...[
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '我的 SOCKS5 代理',
                          style: theme.textTheme.titleMedium,
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _paste,
                          icon: const Icon(
                            Icons.content_paste_rounded,
                            size: 18,
                          ),
                          label: const Text('一键导入'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text('先断开当前连接。可复制代理链接或「地址:端口:用户名:密码」后导入，也可手动填写。'),
                    if (_notice != null)
                      Text(_notice!, style: TextStyle(color: c.primary)),
                    const SizedBox(height: 18),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 2, child: field(0, '域名或公网 IPv4')),
                        const SizedBox(width: 12),
                        Expanded(child: field(1, '端口', hint: '1080')),
                      ],
                    ),
                    const SizedBox(height: 14),
                    field(2, '用户名（可选）'),
                    const SizedBox(height: 14),
                    field(3, '密码（可选）'),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_tls),
                      value: _tls == null
                          ? 'auto'
                          : _tls!
                              ? 'tls'
                              : 'plain',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '代理协议',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('自动识别')),
                        DropdownMenuItem(
                          value: 'plain',
                          child: Text('普通 SOCKS5'),
                        ),
                        DropdownMenuItem(
                          value: 'tls',
                          child: Text('SOCKS5 over TLS'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                                _tls = v == 'auto' ? null : v == 'tls';
                                _message = null;
                                _notice = null;
                                _consent = false;
                              }),
                    ),
                    const SizedBox(height: 6),
                    if (_tls == null)
                      Text(
                        '先识别协议，不发送账号密码。若需明文传输，将单独确认。',
                        style: theme.textTheme.bodySmall,
                      ),
                    if (_tls == true)
                      Text(
                        '需要服务商支持 TLS，并提供匹配域名或 IP 的证书。',
                        style: theme.textTheme.bodySmall,
                      ),
                    if (_tls == false)
                      Text(
                        '普通 SOCKS5 在 Cloud 入口到 S5 的链路上传输明文账号和密码，请确认信任该网络。',
                        style: TextStyle(color: c.error),
                      ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('转发 UDP'),
                      subtitle: const Text('游戏或语音可能需要，须由 S5 支持。关闭后阻止 UDP。'),
                      value: _udp,
                      onChanged: _busy ? null : (v) => setState(() => _udp = v),
                    ),
                    CheckboxListTile(
                      value: _consent,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('我有权使用此 S5，同意从现有套餐扣除流量。'),
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _consent = v ?? false),
                    ),
                  ] else if (!_busy) ...[
                    const Text('正在通过 Cloud 连接你的 S5。断开后恢复原订阅，下一次加速需重新填写。'),
                    const SizedBox(height: 14),
                  ],
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _message!,
                          style: TextStyle(color: c.error),
                        ),
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: _busy || !active && !_consent
                        ? null
                        : () => _run(active),
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            active ? Icons.stop_rounded : Icons.bolt_rounded,
                          ),
                    label: Text(
                      _busy
                          ? '请稍候…'
                          : active
                              ? '断开并清除'
                              : '检测并加速',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '凭据仅在本次连接使用，不写入订阅，不加入共享节点。',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

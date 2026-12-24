import 'package:fl_clash/common/personal_s5.dart';
import 'package:fl_clash/controller.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/providers/xboard_user_provider.dart';
import '../shared/widgets/cloud_design.dart';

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
          ? '暂未读取到套餐'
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
  )
  start;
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

  // Consent is scoped to the current form and reset on edits or import.
  // An abandoned detection must never start a plaintext connection.
  Future<bool> _approvePlain() async =>
      mounted &&
      _busy &&
      _consent &&
      _tls == null &&
      ModalRoute.of(context)?.isCurrent == true;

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
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 17,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = cloudTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('自带 S5 加速'),
          backgroundColor: theme.scaffoldBackgroundColor,
          surfaceTintColor: Colors.transparent,
        ),
        body: SafeArea(
          child: ValueListenableBuilder<bool>(
            valueListenable: PersonalS5.active,
            builder: (context, active, _) => LayoutBuilder(
              builder: (context, bounds) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final wide =
                    !active && bounds.maxWidth >= (scale > 1.25 ? 920 : 740);
                final inset = bounds.maxWidth < 480 ? 12.0 : 20.0;
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 1080 : 720),
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(inset, 10, inset, 28),
                      children: [
                        _summary(context, active),
                        const SizedBox(height: 16),
                        if (wide)
                          CloudSurface(
                            padding: const EdgeInsets.all(22),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 11, child: _proxy(context)),
                                const SizedBox(width: 24),
                                Expanded(
                                  flex: 10,
                                  child: _options(context, false),
                                ),
                              ],
                            ),
                          )
                        else ...[
                          if (!active) ...[
                            CloudSurface(child: _proxy(context)),
                            const SizedBox(height: 12),
                          ],
                          CloudSurface(child: _options(context, active)),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(BuildContext context, bool active) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xff141d55),
        borderRadius: BorderRadius.circular(22),
        image: const DecorationImage(
          image: AssetImage('assets/images/cloud_horizon.webp'),
          fit: BoxFit.cover,
          alignment: Alignment.centerRight,
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(
            colors: [Color(0xf9121b52), Color(0xcb203277), Color(0x3218245c)],
            stops: [0, .50, 1],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    active ? Icons.verified_user_rounded : Icons.speed_rounded,
                    color: const Color(0xffb8e4ff),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _busy
                          ? '正在处理连接…'
                          : active
                          ? '正在加速 · 仅本机'
                          : '智能加速 · 自动选择入口',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    widget.remaining,
                    style: const TextStyle(
                      fontSize: 27,
                      height: 1.22,
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.remaining.endsWith('GB')) const Text(
                    '套餐剩余',
                    style: TextStyle(color: Color(0xffdeebff)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '测速和加速使用套餐流量，不另扣余额。',
                style: TextStyle(color: Color(0xffe2edff), fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String text, IconData icon) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _proxy(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 4,
          spacing: 8,
          children: [
            _heading(context, '代理信息', Icons.dns_outlined),
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _paste,
              icon: const Icon(Icons.content_paste_rounded, size: 17),
              style: FilledButton.styleFrom(
                backgroundColor: c.primaryContainer,
                foregroundColor: c.primary,
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              label: const Text('一键导入'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Semantics(
          liveRegion: true,
          child: Text(
            _notice ?? '可粘贴代理链接，或导入「地址:端口:用户名:密码」。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: _notice == null ? c.onSurfaceVariant : c.primary,
            ),
          ),
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, box) {
            final host = field(0, '域名或公网 IPv4');
            final port = field(1, '端口', hint: '1080');
            if (box.maxWidth <
                16 * MediaQuery.textScalerOf(context).scale(15)) {
              return Column(children: [host, const SizedBox(height: 14), port]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: host),
                const SizedBox(width: 10),
                Expanded(child: port),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        field(2, '用户名（可选）'),
        const SizedBox(height: 14),
        field(3, '密码（可选）'),
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 16,
              color: c.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '凭据仅在本次连接使用，不写入订阅。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _options(BuildContext context, bool active) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: c.onSurfaceVariant,
      height: 1.45,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!active) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 40,
              child: _heading(context, '连接选项', Icons.tune_rounded),
            ),
          ),
          const SizedBox(height: 12),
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
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 15,
              ),
            ),
            items: const [
              DropdownMenuItem(value: 'auto', child: Text('自动识别')),
              DropdownMenuItem(value: 'plain', child: Text('普通 SOCKS5')),
              DropdownMenuItem(value: 'tls', child: Text('SOCKS5 over TLS')),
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
          const SizedBox(height: 8),
          Text(
            _tls == null
                ? '优先使用 TLS，识别时不发送账号密码。'
                : _tls!
                ? '仅连接证书与域名或 IP 匹配的代理。'
                : '请仅使用可信的代理服务商。',
            style: caption,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('转发 UDP'),
            subtitle: Text('适用于游戏和语音，需代理支持。', style: caption),
            value: _udp,
            onChanged: _busy ? null : (v) => setState(() => _udp = v),
          ),
          const Divider(),
          CheckboxListTile(
            value: _consent,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              '我有权使用此代理，同意扣除套餐流量。',
              style: TextStyle(fontSize: 13),
            ),
            subtitle: _tls == true
                ? null
                : Text('允许普通 S5，入口至代理的账号密码以明文传输。', style: caption),
            onChanged: _busy
                ? null
                : (v) => setState(() => _consent = v ?? false),
          ),
        ] else ...[
          _heading(context, '当前连接', Icons.shield_outlined),
          const SizedBox(height: 12),
          const Text('正在通过跃连 VPN 使用你的 S5。断开后恢复原订阅，并清除本次填写的代理信息。'),
        ],
        const SizedBox(height: 12),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(_message!, style: TextStyle(color: c.error)),
            ),
          ),
        FilledButton.icon(
          onPressed: _busy || !active && !_consent ? null : () => _run(active),
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(active ? Icons.stop_rounded : Icons.bolt_rounded),
          label: Text(
            _busy
                ? '请稍候…'
                : active
                ? '断开并清除'
                : '检测并加速',
          ),
        ),
      ],
    );
  }
}

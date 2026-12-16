import 'package:fl_clash/xboard/sdk/src/xboard_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ticket_service.dart';

final _tickets = TicketService(
  get: (path) => XBoardClient.instance.sdk.httpService.getRequest(path),
  post: (path, body) =>
      XBoardClient.instance.sdk.httpService.postRequest(path, body),
);

String _time(DateTime? date) =>
    date == null ? '' : DateFormat('yyyy-MM-dd HH:mm').format(date);

void _notify(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<void> _openPanel(BuildContext context) async {
  try {
    if (await launchUrl(
      Uri.parse('https://cloud.ihezu.me/#/ticket'),
      mode: LaunchMode.externalApplication,
    )) {
      return;
    }
  } catch (_) {
    // The host might not have a browser registered.
  }
  if (context.mounted) _notify(context, '请在浏览器打开 cloud.ihezu.me 查看我的工单');
}

class OnlineSupportPage extends StatefulWidget {
  const OnlineSupportPage({super.key});

  static Future<bool> createTicket(
    BuildContext context, {
    String? subject,
    String? messageHint,
  }) async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _Compose(subject: subject, messageHint: messageHint),
      ),
    );
    if (sent == true && context.mounted) _notify(context, '工单已提交');
    return sent == true;
  }

  @override
  State<OnlineSupportPage> createState() => _OnlineSupportPageState();
}

class _OnlineSupportPageState extends State<OnlineSupportPage> {
  late Future<List<SupportTicket>> _items = _tickets.list();

  void _refresh() => setState(() => _items = _tickets.list());

  Future<void> _create() async {
    final sent = await OnlineSupportPage.createTicket(context);
    if (sent && mounted) _refresh();
  }

  Future<void> _view(SupportTicket ticket) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => _Detail(id: ticket.id)));
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的工单'),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _create,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建工单'),
            ),
          ),
        ],
      ),
      body: _Content<List<SupportTicket>>(
        future: _items,
        refresh: _refresh,
        builder: (items) {
          if (items.isEmpty) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 36,
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(
                        Icons.support_agent,
                        size: 36,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text('还没有工单', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(
                      '向客服提交问题后，可以在这里查看进度和回复。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 18),
                    OutlinedButton(
                      onPressed: _create,
                      child: const Text('联系支持'),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final item = items[i];
              return Card.outlined(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  title: Text(
                    item.subject,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '#${item.id}   ${_time(item.updatedAt)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  trailing: _Status(item),
                  onTap: () => _view(item),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.ticket);
  final SupportTicket ticket;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ticket.canReply
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          ticket.stateLabel,
          style: TextStyle(
            color: ticket.canReply
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

class _Content<T extends Object> extends StatelessWidget {
  const _Content({
    required this.future,
    required this.refresh,
    required this.builder,
  });
  final Future<T> future;
  final VoidCallback refresh;
  final Widget Function(T) builder;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: FutureBuilder<T>(
              future: future,
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snap.hasData) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off_outlined, size: 36),
                          const SizedBox(height: 12),
                          const Text(
                            '暂时无法加载工单，请检查网络和登录状态。',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: refresh,
                            child: const Text('重新加载'),
                          ),
                          TextButton(
                            onPressed: () => _openPanel(context),
                            child: const Text('在官网查看工单'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return builder(snap.requireData);
              },
            ),
          ),
        ),
      );
}

class _Detail extends StatefulWidget {
  const _Detail({required this.id});
  final int id;

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  late Future<SupportTicket> _item = _tickets.detail(widget.id);

  void _refresh() => setState(() => _item = _tickets.detail(widget.id));

  Future<void> _reply(SupportTicket ticket) async {
    final sent = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => _Compose(ticket: ticket)));
    if (sent == true && mounted) {
      _notify(context, '回复已发送');
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('工单 #${widget.id}'),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _Content<SupportTicket>(
        future: _item,
        refresh: _refresh,
        builder: (item) => Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SelectableText(
                          item.subject,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(width: 12),
                      _Status(item),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (item.messages.isEmpty)
                    TextButton(
                      onPressed: () => _openPanel(context),
                      child: const Text('暂无消息，在官网查看工单'),
                    ),
                  for (final msg in item.messages)
                    Card.filled(
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      color: msg.mine == true
                          ? theme.colorScheme.surfaceContainer
                          : theme.colorScheme.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  msg.mine == null
                                      ? '消息'
                                      : msg.mine!
                                          ? '我'
                                          : '客服',
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  _time(msg.sentAt),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SelectableText(msg.body),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: item.canReply
                  ? SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _reply(item),
                        icon: const Icon(Icons.reply),
                        label: const Text('回复工单'),
                      ),
                    )
                  : Text(item.status == 1 ? '工单已关闭，如有其他问题请新建工单。' : '请刷新工单状态。'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Compose extends StatefulWidget {
  const _Compose({this.ticket, this.subject, this.messageHint});
  final SupportTicket? ticket;
  final String? subject;
  final String? messageHint;

  @override
  State<_Compose> createState() => _ComposeState();
}

class _ComposeState extends State<_Compose> {
  final _form = GlobalKey<FormState>();
  late final _subject = TextEditingController(text: widget.subject);
  final _message = TextEditingController();
  int _level = 1;
  bool _sending = false;
  bool _failed = false;

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || !_form.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _failed = false;
    });
    try {
      final ticket = widget.ticket;
      if (ticket != null) {
        await _tickets.reply(ticket, _message.text);
      } else {
        await _tickets.create(_subject.text, _message.text, _level);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _sending = false;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ticket = widget.ticket;
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(title: Text(ticket == null ? '新建工单' : '回复工单')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    if (ticket == null) ...[
                      TextFormField(
                        controller: _subject,
                        enabled: !_sending,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: '主题',
                          hintText: '简要说明需要帮助的问题',
                          border: OutlineInputBorder(),
                        ),
                        validator: (s) =>
                            (s ?? '').trim().isEmpty ? '请输入主题' : null,
                      ),
                      const SizedBox(height: 20),
                      Text('优先级', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('低')),
                          ButtonSegment(value: 1, label: Text('中')),
                          ButtonSegment(value: 2, label: Text('高')),
                        ],
                        selected: {_level},
                        onSelectionChanged: _sending
                            ? null
                            : (values) => setState(() => _level = values.first),
                      ),
                    ] else
                      Text(ticket.subject, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _message,
                      enabled: !_sending,
                      minLines: 5,
                      maxLines: 12,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        labelText: ticket == null ? '问题描述' : '回复内容',
                        hintText: ticket == null
                            ? widget.messageHint ?? '请提供设备型号、出错时间和具体表现'
                            : '请输入回复内容',
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                      validator: (s) =>
                          (s ?? '').trim().isEmpty ? '请输入内容' : null,
                    ),
                    const SizedBox(height: 10),
                    Text('请勿发送密码、验证码或订阅链接。', style: theme.textTheme.bodySmall),
                    const SizedBox(height: 20),
                    if (_failed) ...[
                      Text(
                        '未能确认提交结果。请先查看官网工单，避免重复发送。',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      TextButton(
                        onPressed: () => _openPanel(context),
                        child: const Text('在官网查看工单'),
                      ),
                    ],
                    FilledButton(
                      onPressed: _sending ? null : _send,
                      child: Text(
                        _sending
                            ? '正在提交…'
                            : ticket == null
                                ? '提交工单'
                                : '发送回复',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

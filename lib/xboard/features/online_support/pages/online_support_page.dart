import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../shared/customer_api.dart';
import '../../shared/widgets/cloud_design.dart';
import '../services/conversation.dart';
import '../services/ticket_service.dart';
import '../widgets/chat_bubble.dart';

class OnlineSupportPage extends StatefulWidget {
  final String? subject, messageHint, orderNumber;
  final Conversation? conversation;
  final Future<Uint8List?> Function()? pick;
  const OnlineSupportPage({
    super.key,
    this.subject,
    this.messageHint,
    this.orderNumber,
    this.conversation,
    this.pick,
  });

  static Future<bool> createTicket(
    BuildContext context, {
    String? subject,
    String? messageHint,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            OnlineSupportPage(subject: subject, messageHint: messageHint),
      ),
    );
    return true;
  }

  @override
  State<OnlineSupportPage> createState() => _SupportState();
}

class _SupportState extends State<OnlineSupportPage>
    with WidgetsBindingObserver {
  final _editor = TextEditingController();
  final _list = ScrollController();
  final _focus = FocusNode();
  late final Conversation _chat =
      widget.conversation ?? Conversation(CustomerApi());
  final _photos = <Uint8List>[];
  List<SupportTicket> _threads = [];
  SupportTicket? _room;
  Timer? _timer;
  bool _loading = true,
      _sending = false,
      _picking = false,
      _refreshing = false,
      _active = true,
      _signedOut = false;
  int? _archive;
  String? _error, _uploadId;
  bool _unknown = false, _missed = false;
  bool get _locked =>
      _signedOut || _sending || _picking || _loading || _archive != null;
  int _session = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _chat.dispose();
    _editor.dispose();
    _focus.dispose();
    _list.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active) {
      _refresh();
    } else {
      _timer?.cancel();
    }
  }

  void _changed() {
    _timer?.cancel();
    _session++;
    _editor.clear();
    setState(() {
      _signedOut = true;
      _room = null;
      _threads = [];
      _photos.clear();
      _loading = false;
      _sending = false;
      _error = '登录状态已变化，请重新登录后打开客服。';
    });
  }

  void _later() {
    _timer?.cancel();
    if (_active && !_signedOut && _archive == null) {
      _timer = Timer(Duration(seconds: _room?.canReply == true ? 5 : 14), () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _refresh();
        } else if (mounted) {
          _later();
        }
      });
    }
  }

  Future<void> _refresh({bool afterSend = false}) async {
    if (_refreshing || _sending || _signedOut || !mounted) return;
    final key = ++_session;
    _refreshing = true;
    _timer?.cancel();
    try {
      final old = _room;
      final threads = await _chat.list();
      final id = _archive ??
          threads.where((t) => t.canReply).firstOrNull?.id ??
          threads.firstOrNull?.id;
      final room = id == null ? null : await _chat.detail(id);
      if (!mounted || key != _session) return;
      final changed =
          old?.id != id || old?.messages.length != room?.messages.length;
      final bottom = !_list.hasClients ||
          _list.offset < 100 ||
          afterSend ||
          _loading ||
          old?.id != id;
      setState(() {
        _room = room;
        _threads = threads;
        if (!_unknown) _error = null;
        if (changed && !bottom) _missed = true;
      });
      if (changed && bottom) _toBottom();
    } on SessionChanged {
      if (mounted && key == _session) _changed();
    } catch (_) {
      if (mounted && key == _session) {
        setState(() {
          _error = afterSend ? '已发送，暂时无法刷新消息。' : '暂时无法同步消息，请检查网络后重试。';
        });
      }
    } finally {
      if (mounted && key == _session) {
        setState(() {
          _refreshing = false;
          _loading = false;
        });
        _later();
      }
    }
  }

  void _toBottom() {
    _missed = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _list.hasClients) _list.jumpTo(0);
    });
  }

  Future<void> _send() async {
    final text = _editor.text.trim();
    if (_locked || _unknown || (text.isEmpty && _photos.isEmpty)) return;
    if (text.runes.length > 3000) {
      setState(() => _error = '单条消息最多 3000 字，请分开发送。');
      return;
    }
    final room = _room;
    final active = room?.canReply == true ? room : null;
    _session++;
    _refreshing = false;
    _timer?.cancel();
    setState(() {
      _sending = true;
      _error = null;
    });
    bool success = false;
    try {
      final subject = widget.subject ??
          (text.isEmpty
              ? '图片咨询'
              : String.fromCharCodes(
                  text.replaceAll(RegExp(r'\s+'), ' ').runes.take(32),
                ));
      _uploadId ??= const Uuid().v4().replaceAll('-', '');
      await _chat.send(active, text, subject, List.of(_photos), _uploadId!);
      if (!mounted) return;
      _editor.clear();
      setState(() {
        _photos.clear();
        _uploadId = null;
        _missed = false;
      });
      success = true;
    } on SessionChanged {
      if (mounted) _changed();
    } catch (_) {
      if (mounted) {
        setState(() {
          _unknown = true;
          _error = '未能确认送达。请核对最新消息，避免重复发送。';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        await _refresh(afterSend: success);
      }
    }
  }

  Future<void> _pick() async {
    if (_locked || _photos.length >= 3) return;
    setState(() => _picking = true);
    try {
      final image = await (widget.pick ?? pickScreenshot)();
      if (mounted && !_signedOut && image != null) {
        setState(() {
          _photos.add(image);
          _uploadId = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '图片读取失败，请选择较小的截图或照片。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _start(String value) {
    if (_locked) return;
    _editor.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _uploadId = null;
    _focus.requestFocus();
  }

  void _switch(int? archive) {
    if (_sending || _picking || _signedOut) return;
    _session++;
    _refreshing = false;
    setState(() {
      _archive = archive;
      _loading = true;
      _room = null;
      _missed = false;
    });
    _refresh();
  }

  Future<void> _history() async {
    final id = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 620),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('聊天记录', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final t in _threads)
                    ListTile(
                      leading: const Icon(Icons.chat_bubble_outline_rounded),
                      title: Text(
                        t.subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: t.updatedAt == null
                          ? null
                          : Text(
                              DateFormat(
                                'yyyy-MM-dd  HH:mm',
                              ).format(t.updatedAt!),
                            ),
                      trailing: Text(t.canReply ? '当前对话' : '查看'),
                      onTap: () => Navigator.pop(ctx, t.canReply ? 0 : t.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (mounted && id != null) _switch(id == 0 ? null : id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = cloudTheme(Theme.of(context)), c = theme.colorScheme;
    final messages = _room?.messages ?? <SupportMessage>[];
    final waiting =
        _room?.canReply == true && messages.lastOrNull?.mine == true;
    final draft = widget.orderNumber;
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: c.surfaceContainerLow,
          scrolledUnderElevation: 0,
          titleSpacing: Navigator.of(context).canPop() ? 0 : 16,
          title: Row(
            children: [
              const SupportAvatar(size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _archive == null ? '在线客服' : '聊天记录',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      _archive != null
                          ? '历史对话'
                          : waiting
                              ? '已发送，等待客服回复'
                              : '跃连 VPN 客户支持',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (_threads.isNotEmpty)
              IconButton(
                tooltip: '聊天记录',
                icon: const Icon(Icons.history_rounded),
                onPressed: _sending ? null : _history,
              ),
            IconButton(
              tooltip: '刷新消息',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _refreshing || _signedOut || _sending
                  ? null
                  : () => _refresh(),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 790),
              child: Column(
                children: [
                  if (_error != null)
                    Container(
                      color: c.errorContainer,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _error!,
                              style: TextStyle(
                                fontSize: 13,
                                color: c.onErrorContainer,
                              ),
                            ),
                          ),
                          if (!_signedOut)
                            TextButton(
                              onPressed: _refreshing
                                  ? null
                                  : () {
                                      if (_unknown) {
                                        setState(() {
                                          _unknown = false;
                                          _error = null;
                                        });
                                      }
                                      _refresh();
                                    },
                              child: Text(_unknown ? '已核对' : '重试'),
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : messages.isEmpty
                            ? _intro(c, theme)
                            : ListView.builder(
                                controller: _list,
                                reverse: true,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding:
                                    const EdgeInsets.fromLTRB(14, 2, 14, 16),
                                itemCount: messages.length,
                                itemBuilder: (_, i) {
                                  final m = messages[messages.length - 1 - i];
                                  return ChatBubble(
                                    key: ValueKey((_room!.id, m.id, m.sentAt)),
                                    message: m,
                                    thread: _room!.id,
                                    source: _chat,
                                  );
                                },
                              ),
                  ),
                  if (_missed)
                    TextButton.icon(
                      icon: const Icon(Icons.arrow_downward_rounded),
                      label: const Text('查看最新消息'),
                      onPressed: () => setState(_toBottom),
                    ),
                  if (_archive != null)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: FilledButton(
                        onPressed: () => _switch(null),
                        child: const Text('回到当前对话'),
                      ),
                    )
                  else if (!_signedOut) ...[
                    if (_room != null && !_room!.canReply)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text(
                          '上次对话已结束，发送消息即可继续咨询',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (!_loading &&
                        (draft != null ||
                            messages.isEmpty ||
                            widget.subject != null))
                      _prompts(c),
                    _composer(c),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro(ColorScheme c, ThemeData theme) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 470),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: LinearGradient(
                  colors: [c.primaryContainer, c.surfaceContainerLow],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.waving_hand_rounded,
                    color: Color(0xffec9b22),
                    size: 28,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '你好，需要什么帮助？',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    '可以直接发消息或截图。请遮住密码、订阅链接和钱包密钥。',
                    style: TextStyle(height: 1.55, color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (!_signedOut && widget.subject == null) ...[
            const SizedBox(height: 20),
            Align(
                alignment: Alignment.centerLeft,
                child: Container(
                    constraints: const BoxConstraints(maxWidth: 470),
                    decoration: BoxDecoration(
                        color: c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(20)),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('常见问题',
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          for (final entry in const {
                            '连接不上怎么办？':
                                '先切换一条线路试试。如果仍然无法连接，请告诉我们你的设备、网络类型和出错提示。',
                            '付款后还没开通怎么办？':
                                '请在付款页查询到账状态，先不要重复转账。如果等待较久，请把订单号发给客服核对。',
                            'USDT 和 USDC 选哪条网络？':
                                'USDT 选择 TRON（TRC20），原生 USDC 选择 Base 主网。请核对付款页显示的币种、网络和金额。',
                          }.entries)
                            ExpansionTile(
                                title: Text(entry.key,
                                    style: theme.textTheme.bodyMedium),
                                dense: true,
                                tilePadding: EdgeInsets.zero,
                                childrenPadding:
                                    const EdgeInsets.only(bottom: 14),
                                shape: const Border(),
                                collapsedShape: const Border(),
                                children: [
                                  Text(entry.value,
                                      style: TextStyle(
                                          height: 1.6,
                                          color: c.onSurfaceVariant))
                                ]),
                        ]))),
          ],
        ],
      );

  Widget _prompts(ColorScheme c) {
    final draft = widget.orderNumber;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: [
          if (draft != null) _quick('附上订单号', '订单号 $draft'),
          if (widget.subject != null && draft == null)
            _quick(widget.subject!, '${widget.subject}：'),
          if (draft == null && widget.subject == null) ...[
            _quick('无法连接', '连接时遇到了问题，'),
            _quick('付款未到账', '我已付款，套餐还没有开通。'),
            _quick('续费咨询', '我想续费，'),
          ],
        ],
      ),
    );
  }

  Widget _quick(String label, String text) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ActionChip(
          label: Text(label),
          onPressed: _locked
              ? null
              : () {
                  if (widget.orderNumber != null) {
                    final code = '订单号 ${widget.orderNumber}';
                    if (!_editor.text.contains(code)) {
                      _start('$code\n${_editor.text}');
                    }
                  } else {
                    _start(
                        _editor.text.isEmpty ? text : '${_editor.text}\n$text');
                  }
                },
        ),
      );

  Widget _composer(ColorScheme c) => Container(
        decoration: BoxDecoration(
          color: c.surfaceContainerLow,
          border: Border(top: BorderSide(color: c.outlineVariant)),
        ),
        padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_photos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    for (int i = 0; i < _photos.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Stack(
                          children: [
                            GestureDetector(
                              onTap: () => viewPhoto(context, _photos[i]),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(
                                  _photos[i],
                                  width: 62,
                                  height: 62,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            Positioned(
                              top: 1,
                              right: 1,
                              child: IconButton.filled(
                                tooltip: '移除图片',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 25,
                                  height: 25,
                                ),
                                icon: const Icon(Icons.close, size: 15),
                                onPressed: _locked
                                    ? null
                                    : () => setState(() {
                                          _photos.removeAt(i);
                                          _uploadId = null;
                                        }),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: '添加图片',
                  onPressed: _locked || _photos.length == 3 ? null : _pick,
                  icon: _picking
                      ? const SizedBox.square(
                          dimension: 21,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_photo_alternate_outlined),
                ),
                Expanded(
                  child: TextField(
                    controller: _editor,
                    focusNode: _focus,
                    readOnly: _sending,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 3000,
                    keyboardType: TextInputType.multiline,
                    onChanged: (_) => _uploadId = null,
                    decoration: InputDecoration(
                      hintText: widget.messageHint ?? '输入消息…',
                      counterText: '',
                      filled: true,
                      fillColor: c.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _editor,
                  builder: (_, value, __) => IconButton.filled(
                    tooltip: '发送消息',
                    onPressed: _locked ||
                            _unknown ||
                            (value.text.trim().isEmpty && _photos.isEmpty)
                        ? null
                        : _send,
                    icon: _sending
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_upward_rounded),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
}

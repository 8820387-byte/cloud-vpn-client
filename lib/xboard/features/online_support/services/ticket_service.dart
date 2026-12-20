typedef TicketJson = Map<String, dynamic>;

int? _number(Object? value) => int.tryParse('$value');

DateTime? _date(Object? raw) {
  final n = _number(raw);
  if (n == null) return DateTime.tryParse('$raw')?.toLocal();
  if (n < 1 || n > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(n < 100000000000 ? n * 1000 : n);
}

class SupportMessage {
  final int? id;
  final String body;
  final bool? mine;
  final DateTime? sentAt;

  SupportMessage._(TicketJson json, int? owner)
      : id = _number(json['id']),
        body = json['message'] as String,
        sentAt = _date(json['created_at']),
        mine = switch (json['is_me']) {
          true || 1 || '1' || 'true' => true,
          false || 0 || '0' || 'false' => false,
          _ => owner != null && _number(json['user_id']) != null
              ? owner == _number(json['user_id'])
              : null,
        };
}

class SupportTicket {
  final int id;
  final String subject;
  final DateTime? updatedAt;
  final int? status;
  final int? replyStatus;
  final List<SupportMessage> messages;

  SupportTicket._(TicketJson json, this.id, this.messages)
      : subject = json['subject'] as String,
        updatedAt = _date(json['updated_at'] ?? json['created_at']),
        status = _number(json['status']),
        replyStatus = _number(json['reply_status']);

  factory SupportTicket.parse(TicketJson json) {
    final id = _number(json['id']);
    if (id == null || id <= 0 || json['subject'] is! String) {
      throw const FormatException('Invalid ticket');
    }
    final raw = json['messages'] ?? json['message'];
    final owner = _number(json['user_id']);
    final messages = <SupportMessage>[];
    if (raw is List) {
      for (final item in raw) {
        messages.add(SupportMessage._(item as TicketJson, owner));
      }
      if (messages.isNotEmpty &&
          messages.every((m) => m.sentAt != null) &&
          messages.first.sentAt!.isAfter(messages.last.sentAt!)) {
        return SupportTicket._(json, id, messages.reversed.toList());
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      messages.add(
        SupportMessage._({
          'message': raw,
          'created_at': json['created_at'],
          'is_me': true,
        }, owner),
      );
    }
    return SupportTicket._(json, id, messages);
  }

  bool get canReply => status == 0;

  String get stateLabel {
    if (status == 1) return '已关闭';
    if (!canReply) return '状态未知';
    final mine = messages.isEmpty ? null : messages.last.mine;
    if (mine != null) return mine ? '待回复' : '已回复';
    // Match the pinned XBoard SDK's Ticket.replyStatus.
    return switch (replyStatus) {
      0 => '已回复',
      1 => '待回复',
      _ => '处理中',
    };
  }
}

/// Uses the SDK's authenticated transport. Deployments differ on whether
/// save returns a ticket or a bool, and on the message(s) property name.
class TicketService {
  final Future<TicketJson> Function(String path) get;
  final Future<TicketJson> Function(String path, TicketJson fields) post;
  static const _base = '/api/v1/user/ticket';

  const TicketService({required this.get, required this.post});

  static Object? _data(TicketJson result) {
    if (result['success'] != true && result['status'] != 'success') {
      throw const FormatException('Ticket request failed');
    }
    final data = result['data'];
    // The SDK wraps bare {"data": ...} envelopes one level deeper.
    if (data is TicketJson &&
        data.containsKey('data') &&
        !data.containsKey('id')) {
      if (data['success'] == false || data['error'] != null) {
        throw const FormatException('Ticket request failed');
      }
      return data['data'];
    }
    return data;
  }

  Future<List<SupportTicket>> list() async {
    final raw = _data(await get('$_base/fetch'));
    if (raw is! List) throw const FormatException('Invalid ticket list');
    final items = raw.map((j) => SupportTicket.parse(j as TicketJson)).toList();
    items.sort((a, b) {
      final order = (b.updatedAt?.millisecondsSinceEpoch ?? 0).compareTo(
        a.updatedAt?.millisecondsSinceEpoch ?? 0,
      );
      return order != 0 ? order : b.id.compareTo(a.id);
    });
    return items;
  }

  Future<SupportTicket> detail(int id) async {
    final raw = _data(await get('$_base/fetch?id=$id'));
    final ticket = SupportTicket.parse(raw as TicketJson);
    if (ticket.id != id) throw const FormatException('Wrong ticket');
    return ticket;
  }

  Future<void> _send(String path, TicketJson fields) async {
    final data = _data(await post('$_base/$path', fields));
    if (data == true ||
        data is int && data > 0 ||
        data is TicketJson && (_number(data['id']) ?? 0) > 0) {
      return;
    }
    throw const FormatException('Unconfirmed ticket update');
  }

  Future<void> create(String subject, String message, int level) async {
    if (subject.trim().isEmpty ||
        message.trim().isEmpty ||
        level < 0 ||
        level > 2) {
      throw ArgumentError('Invalid ticket');
    }
    await _send('save', {
      'subject': subject.trim(),
      'message': message.trim(),
      'level': level,
    });
  }

  Future<void> reply(SupportTicket ticket, String message) async {
    if (!ticket.canReply || message.trim().isEmpty) {
      throw ArgumentError('Invalid ticket reply');
    }
    await _send('reply', {'id': ticket.id, 'message': message.trim()});
  }
}

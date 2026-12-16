// Run with dart lib/xboard/features/online_support/test/ticket_service_test.dart.
// Synthetic fixtures only. No network, disk storage, login or messages.
import '../services/ticket_service.dart';

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
}

Future<void> rejects(Future<dynamic> call) async {
  try {
    await call;
  } catch (_) {
    return;
  }
  throw StateError('Expected failure');
}

Future<void> main() async {
  const base = '/api/v1/user/ticket';
  final first = {
    'id': 7,
    'subject': 'Test',
    'status': 0,
    'reply_status': 1,
    'updated_at': 1710000000,
    'user_id': 5,
  };
  final second = {
    ...first,
    'id': '8',
    'status': '1',
    'updated_at': '1710000200000',
  };
  var response = <String, dynamic>{
    'success': true,
    'data': [first, second],
  };
  String? path;
  Map<String, dynamic>? posted;
  var writes = 0;
  final api = TicketService(
    get: (url) async {
      path = url;
      return response;
    },
    post: (url, fields) async {
      writes++;
      path = url;
      posted = fields;
      return response;
    },
  );
  final list = await api.list();
  check(path == '$base/fetch' && list.first.id == 8, 'fetch, time ordering');
  check(!list.first.canReply && list.first.stateLabel == '已关闭', 'closed');
  check(list.last.canReply && list.last.stateLabel == '待回复', 'waiting');
  await rejects(api.reply(list.first, 'closed'));
  await rejects(api.reply(list.last, '  '));
  await rejects(api.create('', 'body', 1));
  await rejects(api.create('title', 'body', 9));
  check(writes == 0, 'no invalid requests');

  response = {
    'status': 'success',
    'data': {
      ...first,
      'message': [
        {'message': 'Response', 'created_at': 1700000010, 'is_me': 0},
        {'message': 'Question', 'created_at': 1700000000, 'is_me': true},
      ],
    },
  };
  final detail = await api.detail(7);
  check(path == '$base/fetch?id=7', 'detail route');
  check(
    detail.messages.first.mine == true && detail.messages.last.mine == false,
    'authors',
  );
  check(
    detail.messages.last.body == 'Response' && detail.stateLabel == '已回复',
    'order',
  );
  await rejects(api.detail(8));
  response = {
    'success': true,
    'data': {
      'data': {
        ...first,
        'messages': [
          {'message': 'Question', 'user_id': 5},
        ],
      },
    },
  };
  check((await api.detail(7)).messages.single.mine == true, 'nested messages');
  response = {
    'success': true,
    'data': {'data': true},
  };
  await api.create(' Topic ', ' Text ', 2);
  check(
    path == '$base/save' &&
        posted?['level'] == 2 &&
        posted?['subject'] == 'Topic' &&
        posted?['message'] == 'Text',
    'create',
  );
  response = {'success': true, 'data': first};
  await api.create('Test', 'Body', 1);
  response = {'success': true, 'data': true};
  await api.reply(detail, ' Reply ');
  check(
    path == '$base/reply' &&
        posted?['id'] == 7 &&
        posted?['message'] == 'Reply',
    'reply',
  );
  check(writes == 3, 'single write per action');
  response = {'success': false, 'data': true};
  await rejects(api.reply(detail, 'Test'));
  await rejects(api.list());
  response = {'success': true, 'data': false};
  await rejects(api.create('Test', 'Body', 0));
  response = {'success': true, 'data': '<html>'};
  await rejects(api.list());
  await rejects(api.reply(detail, 'Test'));
  response = {'success': true, 'data': []};
  check((await api.list()).isEmpty, 'empty list');
}

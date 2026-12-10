import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/api/api_chat_service.dart';
import 'package:bt_remote/services/api/api_client.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../auth/api_test_helpers.dart';
import '../auth/fakes.dart';
import 'fake_admin_backend.dart';
import 'fake_chat_backend.dart' show FakeConnector;

/// 管理员一侧的 ApiChatService（M-01 ~ M-03）。用 testWidgets 是为了用它的假时钟。
void main() {
  late FakeAuthService auth;
  late FakeAdminBackend backend;
  late FakeConnector connector;
  late ApiClient client;
  late ApiChatService service;

  /// 三个会话：c1 最旧、c3 最新；c1 有 2 条未读，c3 有 1 条。
  Future<void> setUpService() async {
    auth = FakeAuthService(user: FakeAuthService.admin);
    backend = FakeAdminBackend(adminId: FakeAuthService.admin.id)
      ..addConversation('c1', userName: '用户1111', phone: '138****1111', unread: 2)
      ..addConversation('c2', userName: 'Apple 用户')
      ..addConversation('c3', userName: '用户3333', phone: '139****3333', unread: 1);
    backend
      ..addMessage('c1', fromUser: true, text: '连不上蓝牙')
      ..addMessage('c1', fromUser: true, text: '在吗')
      ..addMessage('c2', fromUser: true, text: '怎么升级')
      ..addMessage('c2', fromUser: false, text: '用 USB 升级')
      ..addMessage('c3', fromUser: true, text: '音量太小');
    connector = FakeConnector();
    client = ApiClient(
      baseUrl: Uri.parse('http://api.test'),
      tokenStore: InMemoryTokenStore(session('a1', 'r1')),
      httpClient: MockClient(backend.handle),
    );
    await client.restore();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  Future<void> start(WidgetTester tester) async {
    service = ApiChatService(client, auth, connect: connector.call);
    await settle(tester);
  }

  void adminTest(String name, Future<void> Function(WidgetTester tester) body) {
    testWidgets(name, (tester) async {
      await setUpService();
      await body(tester);
      service.dispose();
      await tester.pump();
    });
  }

  adminTest('M-01 登录后取会话列表：按最新消息时间从新到旧，带用户名、摘要、时间、未读数', (tester) async {
    await start(tester);

    expect(service.conversations.map((c) => c.id), ['c3', 'c2', 'c1']);
    final c1 = service.conversations.last;
    expect(c1.userName, '用户1111');
    expect(c1.phoneMasked, '138****1111');
    expect(c1.lastMessageText, '在吗');
    expect(c1.lastMessageAt, DateTime.utc(2026, 1, 1, 0, 2).toLocal());
    expect(c1.unreadCount, 2);
    expect(service.unreadCount, 3, reason: '主页红点用所有会话的未读之和');
    expect(service.messages, isEmpty, reason: '还没打开会话');
    expect(backend.requestsTo('/conversations/mine'), isEmpty, reason: '管理员没有自己的会话');
    expect(connector.uris, hasLength(1));
  });

  adminTest('U-05 用户发来图片 / 文件：列表摘要显示 [图片] / [文件] 文件名', (tester) async {
    await start(tester);
    Map<String, dynamic> withAttachment(String kind, String filename) =>
        backend.addMessage('c1', fromUser: true, attachment: {
          'id': 'att-$kind',
          'kind': kind,
          'filename': filename,
          'content_type': 'application/octet-stream',
          'size': 10,
          'width': null,
          'height': null,
        });

    connector.last.push({'type': 'message.created', 'message': withAttachment('image', 'a.jpg')});
    await settle(tester);
    expect(service.conversations.first.id, 'c1');
    expect(service.conversations.first.lastMessageText, '[图片]');

    connector.last.push({'type': 'message.created', 'message': withAttachment('file', '日志.zip')});
    await settle(tester);
    expect(service.conversations.first.lastMessageText, '[文件] 日志.zip');

    // 重新拉列表（last_message 里带附件）也一样。
    await service.refreshConversations();
    await settle(tester);
    expect(service.conversations.first.lastMessageText, '[文件] 日志.zip');
  });

  adminTest('M-02 打开会话：显示历史消息，管理员发的算我方；可以回复', (tester) async {
    await start(tester);

    await service.openConversation('c2');
    await settle(tester);
    expect(service.messages.map((m) => m.text), ['怎么升级', '用 USB 升级']);
    expect(service.messages.map((m) => m.isFromMe), [false, true]);

    await service.sendMessage('还有问题随时联系');
    await settle(tester);
    final sent = service.messages.last;
    expect(sent.status, MessageStatus.sent);
    expect(sent.isFromMe, isTrue);
    expect(backend.conversations['c2']!.messages.last['text'], '还有问题随时联系');
    expect(backend.conversations['c1']!.messages, hasLength(2), reason: '只发到打开的会话');

    // 列表里这一行的摘要跟着变，并排到最前面。
    expect(service.conversations.first.id, 'c2');
    expect(service.conversations.first.lastMessageText, '还有问题随时联系');
  });

  adminTest('M-02 别的管理员回的消息也显示在我方一侧', (tester) async {
    final other = backend.addMessage('c2', fromUser: false, text: '同事回的');
    other['sender_id'] = 'another-admin';
    await start(tester);

    await service.openConversation('c2');
    await settle(tester);
    expect(service.messages.last.text, '同事回的');
    expect(service.messages.last.isFromMe, isTrue);
  });

  adminTest('M-03 打开会话标已读：这个会话的角标清零，别的会话不受影响', (tester) async {
    await start(tester);
    final totals = <int>[];
    service.unreadCountStream.listen(totals.add);

    await service.openConversation('c1');
    await settle(tester);
    service.markAllRead();
    await settle(tester);

    expect(service.conversations.firstWhere((c) => c.id == 'c1').unreadCount, 0);
    expect(service.conversations.firstWhere((c) => c.id == 'c3').unreadCount, 1);
    expect(service.unreadCount, 1);
    expect(totals.last, 1);
    expect(backend.readCalls, [('c1', 2)]);
  });

  adminTest('M-03 用户发来新消息：摘要更新、排到最前、角标加一', (tester) async {
    await start(tester);
    final socket = connector.last;

    final m = backend.addMessage('c1', fromUser: true, text: '还是连不上');
    socket
      ..push({'type': 'message.created', 'message': m})
      ..push({'type': 'unread.updated', 'conversation_id': 'c1', 'unread_count': 3});
    await settle(tester);

    final first = service.conversations.first;
    expect(first.id, 'c1');
    expect(first.lastMessageText, '还是连不上');
    expect(first.unreadCount, 3);
    expect(service.unreadCount, 4);
    expect(service.messages, isEmpty, reason: '没打开这个会话，消息不进当前会话');
  });

  adminTest('正在看的会话收到新消息：直接出现在消息列表里', (tester) async {
    await start(tester);
    await service.openConversation('c1');
    await settle(tester);

    connector.last.push({
      'type': 'message.created',
      'message': backend.addMessage('c1', fromUser: true, text: '新的一条'),
    });
    // 别的会话的消息不会串进来。
    connector.last.push({
      'type': 'message.created',
      'message': backend.addMessage('c3', fromUser: true, text: '另一个用户'),
    });
    await settle(tester);
    expect(service.messages.map((m) => m.text), ['连不上蓝牙', '在吗', '新的一条']);
  });

  adminTest('新用户第一次发消息：列表里没有的会话去后端取，插到最前', (tester) async {
    await start(tester);
    backend.addConversation('c9', userName: '新用户', unread: 1);
    final m = backend.addMessage('c9', fromUser: true, text: '你好');

    connector.last.push({'type': 'message.created', 'message': m});
    await settle(tester);

    expect(backend.requestsTo('/conversations/c9'), hasLength(1));
    expect(service.conversations.first.id, 'c9');
    expect(service.conversations.first.userName, '新用户');
    expect(service.conversations.first.unreadCount, 1);
    expect(service.unreadCount, 4);
  });

  adminTest('用户注销账号（conversation.deleted）：会话从列表里消失并发出通知', (tester) async {
    await start(tester);
    final deleted = <String>[];
    service.conversationDeletedStream.listen(deleted.add);

    connector.last.push({'type': 'conversation.deleted', 'conversation_id': 'c1'});
    await settle(tester);

    expect(service.conversations.map((c) => c.id), ['c3', 'c2']);
    expect(service.unreadCount, 1);
    expect(deleted, ['c1']);
  });

  adminTest('N-04 发送失败的回复留在会话里：切到别的会话再回来还在，可以重发', (tester) async {
    await start(tester);
    await service.openConversation('c1');
    await settle(tester);

    backend.sendFails = true;
    await service.sendMessage('请重启一下播放器');
    await settle(tester);
    expect(service.messages.last.status, MessageStatus.failed);

    service.closeConversation();
    await service.openConversation('c2');
    await settle(tester);
    expect(service.messages.map((m) => m.text), ['怎么升级', '用 USB 升级']);

    service.closeConversation();
    await service.openConversation('c1');
    await settle(tester);
    final failed = service.messages.last;
    expect(failed.text, '请重启一下播放器');
    expect(failed.status, MessageStatus.failed);

    backend.sendFails = false;
    await service.resendMessage(failed.id);
    await settle(tester);
    expect(service.messages.last.status, MessageStatus.sent);
    expect(backend.conversations['c1']!.messages.where((m) => m['text'] == '请重启一下播放器'),
        hasLength(1));
  });

  adminTest('断线重连后重新拉会话列表，并补上打开的会话里漏掉的消息', (tester) async {
    await start(tester);
    await service.openConversation('c1');
    await settle(tester);

    connector.last.serverClose();
    await settle(tester);
    // 断开期间：c1 来了一条，c2 也来了一条。
    backend.addMessage('c1', fromUser: true, text: '断开时发的');
    backend.addMessage('c2', fromUser: true, text: '我也有问题');
    backend.conversations['c2']!.unread = 1;

    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(2));
    expect(service.messages.last.text, '断开时发的');
    expect(service.conversations.first.id, 'c2');
    expect(service.conversations.first.unreadCount, 1);
  });

  adminTest('会话列表翻页：带上最后一行的时间，新的一页接在后面', (tester) async {
    for (var i = 0; i < 60; i++) {
      backend
        ..addConversation('p$i', userName: '用户$i')
        ..addMessage('p$i', fromUser: true);
    }
    await start(tester);
    expect(service.conversations, hasLength(50));
    expect(service.hasMoreConversations, isTrue);

    await service.loadMoreConversations();
    await settle(tester);
    expect(service.conversations, hasLength(63));
    expect(service.hasMoreConversations, isFalse);
    expect(service.conversations.last.id, 'c1');
    final paged = backend.requests.where((r) => r.url.queryParameters.containsKey('before'));
    expect(paged, hasLength(1));

    await service.loadMoreConversations();
    await settle(tester);
    expect(backend.requests.where((r) => r.url.queryParameters.containsKey('before')),
        hasLength(1), reason: '没有更多就不再请求');
  });

  adminTest('退出登录：会话列表清空、未读归零', (tester) async {
    await start(tester);
    await service.openConversation('c1');
    await settle(tester);

    await auth.logout();
    await settle(tester);
    expect(service.conversations, isEmpty);
    expect(service.messages, isEmpty);
    expect(service.unreadCount, 0);
  });
}

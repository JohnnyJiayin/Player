import 'dart:convert';

import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/api/api_chat_service.dart';
import 'package:bt_remote/services/api/api_client.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../auth/api_test_helpers.dart';
import '../auth/fakes.dart';
import 'fake_chat_backend.dart';

/// 用 testWidgets 只是为了用它的假时钟（退避重连、心跳）。
void main() {
  late FakeAuthService auth;
  late FakeChatBackend backend;
  late FakeConnector connector;
  late ApiClient client;
  late ApiChatService service;

  Future<void> setUpService(WidgetTester tester, {bool signedIn = true}) async {
    auth = FakeAuthService(user: signedIn ? FakeAuthService.user : null);
    backend = FakeChatBackend(userId: FakeAuthService.user.id);
    connector = FakeConnector();
    client = ApiClient(
      baseUrl: Uri.parse('http://api.test'),
      tokenStore: InMemoryTokenStore(session('a1', 'r1')),
      httpClient: MockClient(backend.handle),
    );
    await client.restore();
  }

  Future<void> start(WidgetTester tester) async {
    service = ApiChatService(client, auth, connect: connector.call);
    await tester.pump();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
  }

  /// 每个用例结束前释放 Service（取消心跳等定时器）。
  void chatTest(String name, Future<void> Function(WidgetTester tester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      service.dispose();
      await tester.pump();
    });
  }

  chatTest('登录后取会话、最近 30 条消息，并连上 WebSocket', (tester) async {
    await setUpService(tester);
    for (var i = 0; i < 40; i++) {
      backend.addMessage(fromUser: i.isEven);
    }
    backend.unread = 3;
    await start(tester);
    await settle(tester);

    expect(service.messages, hasLength(30));
    expect(service.messages.first.serverId, '11');
    expect(service.messages.last.serverId, '40');
    expect(service.messages.first.isFromMe, isTrue, reason: '奇数 id 是用户自己发的');
    expect(service.hasMoreHistory, isTrue);
    expect(service.unreadCount, 3);
    expect(connector.uris.single.toString(), 'ws://api.test/api/v1/ws?token=a1');
  });

  chatTest('未登录时什么也不做；登录后才开始', (tester) async {
    await setUpService(tester, signedIn: false);
    await start(tester);
    expect(backend.requests, isEmpty);
    expect(connector.uris, isEmpty);

    auth.loginError = null;
    await auth.loginWithSms('13800000000', '123456');
    await settle(tester);
    expect(backend.requestsTo('/conversations/mine'), isNotEmpty);
    expect(connector.uris, hasLength(1));
  });

  chatTest('发送成功：发送中 → 已发送，id 始终是 client_msg_id', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    final statuses = <MessageStatus>[];
    service.messagesStream.listen((l) {
      if (l.isNotEmpty) statuses.add(l.last.status);
    });
    await service.sendMessage('  你好  ');
    await settle(tester);

    final m = service.messages.single;
    expect(m.text, '你好');
    expect(m.status, MessageStatus.sent);
    expect(m.serverId, isNotNull);
    expect(statuses.first, MessageStatus.sending);
    final posted = backend.messages.single;
    expect(posted['client_msg_id'], m.id);
  });

  chatTest('发送失败后重发：用同一个 client_msg_id，不会重复', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    backend.sendFails = true;
    await service.sendMessage('第一条');
    await settle(tester);
    final failed = service.messages.single;
    expect(failed.status, MessageStatus.failed);
    expect(backend.messages, isEmpty);

    backend.sendFails = false;
    await service.resendMessage(failed.id);
    await settle(tester);
    expect(service.messages, hasLength(1));
    expect(service.messages.single.id, failed.id);
    expect(service.messages.single.status, MessageStatus.sent);
    expect(backend.messages, hasLength(1));
  });

  chatTest('服务端已收到但回包丢了：重发拿回同一条，不会多一条', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    backend.dropSendResponse = true;
    await service.sendMessage('第一条');
    await settle(tester);
    final failed = service.messages.single;
    expect(failed.status, MessageStatus.failed);
    expect(backend.messages, hasLength(1));

    backend.dropSendResponse = false;
    await service.resendMessage(failed.id);
    await settle(tester);
    expect(backend.messages, hasLength(1));
    expect(service.messages, hasLength(1));
    expect(service.messages.single.status, MessageStatus.sent);
    expect(service.messages.single.serverId, backend.messages.single['id']);

    final posted = backend.requests
        .where((r) => r.method == 'POST' && r.url.path.endsWith('/messages'))
        .map((r) => bodyOf(r)['client_msg_id'])
        .toList();
    expect(posted, [failed.id, failed.id]);
  });

  chatTest('WebSocket 回显自己的消息：按 client_msg_id 去重；客服消息追加', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    await service.sendMessage('有问题');
    await settle(tester);
    final mine = backend.messages.single;
    connector.last.push({'type': 'message.created', 'message': mine});
    await settle(tester);
    expect(service.messages, hasLength(1));

    final reply = backend.addMessage(fromUser: false, text: '您好');
    connector.last.push({'type': 'message.created', 'message': reply});
    connector.last.push({
      'type': 'unread.updated',
      'conversation_id': FakeChatBackend.conversationId,
      'unread_count': 1,
    });
    await settle(tester);
    expect(service.messages.map((m) => m.text), ['有问题', '您好']);
    expect(service.messages.last.isFromMe, isFalse);
    expect(service.unreadCount, 1);
  });

  chatTest('发送中先收到回显：直接变成已发送，只有一条', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    await service.sendMessage('快');
    await settle(tester);
    connector.last.push({'type': 'message.created', 'message': backend.messages.single});
    await settle(tester);
    expect(service.messages, hasLength(1));
    expect(service.messages.single.status, MessageStatus.sent);
  });

  chatTest('滑到顶部加载更早的消息，加载完不再请求', (tester) async {
    await setUpService(tester);
    for (var i = 0; i < 45; i++) {
      backend.addMessage(fromUser: true);
    }
    await start(tester);
    await settle(tester);
    expect(service.messages, hasLength(30));

    final loading = service.loadOlder();
    expect(service.isLoadingHistory, isTrue);
    await loading;
    expect(service.isLoadingHistory, isFalse);
    expect(service.messages, hasLength(45));
    expect(service.messages.first.serverId, '1');
    expect(service.hasMoreHistory, isFalse);
    expect(backend.requestsTo('/messages').last, contains('before_id=16'));

    final before = backend.requests.length;
    await service.loadOlder();
    expect(backend.requests.length, before);
  });

  chatTest('进入聊天页标已读：提交最新消息 id，未读归零', (tester) async {
    await setUpService(tester);
    backend.addMessage(fromUser: false);
    backend.addMessage(fromUser: false);
    backend.unread = 2;
    await start(tester);
    await settle(tester);
    expect(service.unreadCount, 2);

    service.markAllRead();
    await settle(tester);
    expect(service.unreadCount, 0);
    expect(backend.readCalls, [2]);

    service.markAllRead();
    await settle(tester);
    expect(backend.readCalls, [2], reason: '没有新消息就不重复提交');
  });

  chatTest('退出登录：清空消息、未读归零、断开 WebSocket', (tester) async {
    await setUpService(tester);
    backend.addMessage(fromUser: false);
    backend.unread = 1;
    await start(tester);
    await settle(tester);
    final socket = connector.last;

    await auth.logout();
    await settle(tester);
    expect(service.messages, isEmpty);
    expect(service.unreadCount, 0);
    expect(service.hasMoreHistory, isFalse);
    expect(socket.closedByClient, isTrue);

    await tester.pump(const Duration(seconds: 40));
    expect(connector.uris, hasLength(1), reason: '退出后不再重连');
  });

  chatTest('断线后按 1、2、4 秒退避重连，连上后补拉漏掉的消息', (tester) async {
    await setUpService(tester);
    backend.addMessage(fromUser: true);
    await start(tester);
    await settle(tester);

    connector.fail = true;
    connector.last.serverClose();
    await settle(tester);
    expect(connector.uris, hasLength(1));

    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(2), reason: '1 秒后第一次重连');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(2));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(3), reason: '再等 2 秒');

    // 断开期间客服回了两条。
    backend.addMessage(fromUser: false, text: '断开时的回复一');
    backend.addMessage(fromUser: false, text: '断开时的回复二');
    connector.fail = false;
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(connector.uris, hasLength(4), reason: '再等 4 秒');
    expect(service.messages.map((m) => m.text), ['消息 1', '断开时的回复一', '断开时的回复二']);
  });

  chatTest('退避最长 30 秒', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);
    connector.fail = true;
    connector.last.serverClose();
    await settle(tester);

    // 1 + 2 + 4 + 8 + 16 = 31 秒后是第 6 次连接，之后每 30 秒一次。
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    final n = connector.uris.length;
    await tester.pump(const Duration(seconds: 29));
    await settle(tester);
    expect(connector.uris, hasLength(n));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(n + 1));
  });

  chatTest('关闭码 4401：先刷新令牌，再用新令牌连', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    connector.last.serverClose(4401);
    await settle(tester);
    expect(backend.requestsTo('/auth/refresh', 'POST'), hasLength(1));
    expect(connector.uris.last.queryParameters['token'], 'a2');
  });

  chatTest('普通用户没有会话列表，也不去请求', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    expect(service.conversations, isEmpty);
    await service.refreshConversations();
    await service.openConversation('conv-x');
    await settle(tester);
    expect(backend.requests.where((r) => r.url.path.endsWith('/conversations')), isEmpty);
    expect(backend.requestsTo('/conversations/conv-x/messages'), isEmpty);
  });

  chatTest('N-04 断网时发送：标为失败、不丢；重连补拉之后还在，可以重发', (tester) async {
    await setUpService(tester);
    backend.addMessage(fromUser: false, text: '您好');
    await start(tester);
    await settle(tester);

    // 网络断开：WebSocket 掉线，请求都发不出去。
    backend.offline = true;
    connector.fail = true;
    connector.last.serverClose();
    await settle(tester);
    await service.sendMessage('断网时发的');
    await settle(tester);
    expect(service.messages.last.text, '断网时发的');
    expect(service.messages.last.status, MessageStatus.failed);

    // 网络恢复：自动重连，补上断开期间客服的回复；失败的那条还在最后。
    backend.offline = false;
    connector.fail = false;
    backend.addMessage(fromUser: false, text: '断开时客服回的');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(2));
    expect(service.messages.map((m) => m.text), ['您好', '断开时客服回的', '断网时发的']);
    final failed = service.messages.last;
    expect(failed.status, MessageStatus.failed);

    await service.resendMessage(failed.id);
    await settle(tester);
    expect(service.messages.last.status, MessageStatus.sent);
    expect(backend.messages.where((m) => m['text'] == '断网时发的'), hasLength(1));
  });

  chatTest('N-04 心跳没有回应：当作连接已断，关掉重连并补拉', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);
    final dead = connector.last;

    // 第一次心跳发出去，对面一直没动静。
    await tester.pump(const Duration(seconds: 25));
    expect(dead.sent, hasLength(1));
    backend.addMessage(fromUser: false, text: '连接假死期间的回复');
    await tester.pump(const Duration(seconds: 25));
    expect(dead.closedByClient, isTrue);
    expect(dead.sent, hasLength(1), reason: '不再往死连接上发');

    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(connector.uris, hasLength(2));
    expect(service.messages.single.text, '连接假死期间的回复');
  });

  chatTest('N-04 心跳有回应（或者收到任何推送）就不重连', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);
    final socket = connector.last;

    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 25));
      socket.push({'type': 'pong'});
      await settle(tester);
    }
    expect(socket.sent, hasLength(4));
    expect(socket.closedByClient, isFalse);
    expect(connector.uris, hasLength(1));
  });

  chatTest('每 25 秒发一次心跳', (tester) async {
    await setUpService(tester);
    await start(tester);
    await settle(tester);

    await tester.pump(const Duration(seconds: 24));
    expect(connector.last.sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(connector.last.sent.map(jsonDecode), [
      {'type': 'ping'},
    ]);
  });
}

import 'package:http/http.dart' as http;

import '../auth/api_test_helpers.dart';

/// 内存里的假后端（管理员视角）：多个用户的会话、会话列表、消息、已读。
class FakeAdminBackend {
  FakeAdminBackend({this.adminId = 'a1'});

  final String adminId;
  final Map<String, FakeConversation> conversations = {};
  final List<http.Request> requests = [];

  /// 每次提交已读：(会话 id, 已读到的消息 id)。
  final List<(String, int)> readCalls = [];

  /// 发送消息时网络不通（服务端没收到）。
  bool sendFails = false;

  /// 所有请求都网络不通。
  bool offline = false;

  int _nextId = 1;

  void addConversation(String id, {required String userName, String? phone, int unread = 0}) {
    conversations[id] = FakeConversation(id, userName, phone)..unread = unread;
  }

  Map<String, dynamic> addMessage(
    String conversationId, {
    required bool fromUser,
    String? text,
    String? clientMsgId,
    Map<String, dynamic>? attachment,
  }) {
    final conv = conversations[conversationId]!;
    final id = _nextId++;
    final m = <String, dynamic>{
      'id': '$id',
      'conversation_id': conversationId,
      'sender_id': fromUser ? 'user-of-$conversationId' : adminId,
      'sender_role': fromUser ? 'user' : 'admin',
      'client_msg_id': clientMsgId ?? 'cmid-$id',
      'type': attachment == null ? 'text' : attachment['kind'],
      'text': attachment == null ? text ?? '消息 $id' : '',
      'created_at': DateTime.utc(2026, 1, 1).add(Duration(minutes: id)).toIso8601String(),
      'attachment': attachment,
    };
    conv.messages.add(m);
    return m;
  }

  Map<String, dynamic> summaryOf(String id) => conversations[id]!.summary;

  List<String> requestsTo(String pathSuffix, [String method = 'GET']) => [
        for (final r in requests)
          if (r.method == method && r.url.path.endsWith(pathSuffix)) r.url.toString(),
      ];

  Future<http.Response> handle(http.Request r) async {
    requests.add(r);
    if (offline) throw http.ClientException('offline');
    final path = r.url.path.replaceFirst('/api/v1', '');
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty || parts.first != 'conversations') {
      return errorResponse(404, 'not_found', '内容不存在');
    }

    if (parts.length == 1 && r.method == 'GET') {
      final limit = int.parse(r.url.queryParameters['limit'] ?? '50');
      final before = r.url.queryParameters['before'];
      final all = [
        for (final c in conversations.values)
          if (c.messages.isNotEmpty) c,
      ]..sort((a, b) => b.lastAt.compareTo(a.lastAt));
      final rest = [
        for (final c in all)
          if (before == null || c.lastAt.isBefore(DateTime.parse(before))) c,
      ];
      return jsonResponse({
        'conversations': [for (final c in rest.take(limit)) c.summary],
        'has_more': rest.length > limit,
      });
    }

    final conv = conversations[parts[1]];
    if (conv == null) return errorResponse(404, 'not_found', '内容不存在');

    if (parts.length == 2 && r.method == 'GET') return jsonResponse(conv.summary);

    if (parts.length == 3 && parts[2] == 'messages' && r.method == 'GET') {
      final limit = int.parse(r.url.queryParameters['limit'] ?? '30');
      final before = int.tryParse(r.url.queryParameters['before_id'] ?? '');
      final older = [
        for (final m in conv.messages)
          if (before == null || int.parse(m['id'] as String) < before) m,
      ];
      final page = older.length > limit ? older.sublist(older.length - limit) : older;
      return jsonResponse({'messages': page, 'has_more': older.length > limit});
    }

    if (parts.length == 3 && parts[2] == 'messages' && r.method == 'POST') {
      if (sendFails) throw http.ClientException('offline');
      final body = bodyOf(r);
      final existing = conv.messages.where((m) => m['client_msg_id'] == body['client_msg_id']);
      if (existing.isNotEmpty) return jsonResponse(existing.first);
      final m = addMessage(
        conv.id,
        fromUser: false,
        text: body['text'] as String,
        clientMsgId: body['client_msg_id'] as String,
      );
      return jsonResponse(m, 201);
    }

    if (parts.length == 3 && parts[2] == 'read' && r.method == 'POST') {
      readCalls.add((conv.id, bodyOf(r)['last_read_message_id'] as int));
      conv.unread = 0;
      return http.Response('', 204);
    }
    return errorResponse(404, 'not_found', '内容不存在');
  }
}

class FakeConversation {
  FakeConversation(this.id, this.userName, this.phone);

  final String id;
  final String userName;
  final String? phone;
  final List<Map<String, dynamic>> messages = [];
  int unread = 0;

  DateTime get lastAt => DateTime.parse(messages.last['created_at'] as String);

  Map<String, dynamic> get summary => {
        'id': id,
        'user': {
          'id': 'user-of-$id',
          'role': 'user',
          'display_name': userName,
          'phone_masked': phone,
        },
        'unread_count': unread,
        'last_message_at': messages.isEmpty ? null : messages.last['created_at'],
        'last_message': messages.isEmpty ? null : messages.last,
      };
}

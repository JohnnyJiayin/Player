import 'dart:async';
import 'dart:convert';

import 'package:bt_remote/services/api/chat_socket.dart';
import 'package:http/http.dart' as http;

import '../auth/api_test_helpers.dart';

/// 内存里的假后端：按接口约定 6.3 回应会话、消息、已读、刷新令牌。
class FakeChatBackend {
  FakeChatBackend({required this.userId, this.adminId = 'admin-1'});

  final String userId;
  final String adminId;
  static const conversationId = 'conv-1';

  final List<Map<String, dynamic>> messages = [];
  int unread = 0;
  int _nextId = 1;
  final List<http.Request> requests = [];
  final List<int> readCalls = [];

  /// 发送消息时网络不通（服务端没收到）。
  bool sendFails = false;

  /// 服务端收到并保存了，但回包丢了。
  bool dropSendResponse = false;

  /// 所有请求都网络不通。
  bool offline = false;

  /// 上传附件时网络不通。
  bool uploadFails = false;

  /// 收到的上传：表单字段 + 文件名 + 文件内容长度。
  final List<Map<String, String>> uploads = [];

  /// 附件 id → 内容（下载用）。
  final Map<String, List<int>> attachmentContents = {};
  final Map<String, Map<String, dynamic>> attachments = {};
  int _nextAttachment = 1;

  /// 加一个附件（比如客服发来的图片），返回附件 JSON。
  Map<String, dynamic> addAttachment({
    String kind = 'image',
    String filename = 'photo.png',
    List<int> content = const [1, 2, 3],
    int? width = 800,
    int? height = 600,
  }) {
    final id = 'att-${_nextAttachment++}';
    final a = {
      'id': id,
      'kind': kind,
      'filename': filename,
      'content_type': kind == 'image' ? 'image/png' : 'application/octet-stream',
      'size': content.length,
      'width': kind == 'image' ? width : null,
      'height': kind == 'image' ? height : null,
    };
    attachments[id] = a;
    attachmentContents[id] = content;
    return a;
  }

  Map<String, dynamic> addMessage({
    required bool fromUser,
    String? text,
    String? clientMsgId,
    Map<String, dynamic>? attachment,
  }) {
    final id = _nextId++;
    final m = {
      'id': '$id',
      'conversation_id': conversationId,
      'sender_id': fromUser ? userId : adminId,
      'sender_role': fromUser ? 'user' : 'admin',
      'client_msg_id': clientMsgId ?? 'cmid-$id',
      'type': attachment == null ? 'text' : attachment['kind'],
      'text': attachment == null ? text ?? '消息 $id' : '',
      'created_at': DateTime.utc(2026, 1, 1).add(Duration(minutes: id)).toIso8601String(),
      'attachment': attachment,
    };
    messages.add(m);
    return m;
  }

  List<String> requestsTo(String pathSuffix, [String method = 'GET']) => [
        for (final r in requests)
          if (r.method == method && r.url.path.endsWith(pathSuffix)) r.url.toString(),
      ];

  Future<http.Response> handle(http.Request r) async {
    requests.add(r);
    if (offline) throw http.ClientException('offline');
    final path = r.url.path.replaceFirst('/api/v1', '');
    if (path == '/conversations/mine' && r.method == 'GET') {
      return jsonResponse({
        'id': conversationId,
        'user_id': userId,
        'unread_count': unread,
        'last_message_at': messages.isEmpty ? null : messages.last['created_at'],
      });
    }
    if (path == '/conversations/$conversationId/messages' && r.method == 'GET') {
      final limit = int.parse(r.url.queryParameters['limit'] ?? '30');
      final before = int.tryParse(r.url.queryParameters['before_id'] ?? '');
      final older = [
        for (final m in messages)
          if (before == null || int.parse(m['id'] as String) < before) m,
      ];
      final page = older.length > limit ? older.sublist(older.length - limit) : older;
      return jsonResponse({'messages': page, 'has_more': older.length > limit});
    }
    if (path == '/conversations/$conversationId/messages' && r.method == 'POST') {
      if (sendFails) throw http.ClientException('offline');
      final body = bodyOf(r);
      final existing = messages.where((m) => m['client_msg_id'] == body['client_msg_id']);
      if (existing.isNotEmpty) return jsonResponse(existing.first);
      final attachmentId = body['attachment_id'] as String?;
      if (attachmentId != null && !attachments.containsKey(attachmentId)) {
        return errorResponse(400, 'invalid_attachment', '附件不存在，请重新发送');
      }
      final m = addMessage(
        fromUser: true,
        text: body['text'] as String?,
        clientMsgId: body['client_msg_id'] as String,
        attachment: attachmentId == null ? null : attachments[attachmentId],
      );
      if (dropSendResponse) throw http.ClientException('connection reset');
      return jsonResponse(m, 201);
    }
    if (path == '/conversations/$conversationId/attachments' && r.method == 'POST') {
      if (uploadFails) throw http.ClientException('offline');
      final form = _parseMultipart(r);
      uploads.add(form);
      final a = addAttachment(
        kind: form['kind'] ?? 'file',
        filename: form['filename']!,
        content: List.filled(int.parse(form['length']!), 0),
        width: int.tryParse(form['width'] ?? ''),
        height: int.tryParse(form['height'] ?? ''),
      );
      return jsonResponse(a, 201);
    }
    if (path.startsWith('/attachments/') && r.method == 'GET') {
      final content = attachmentContents[path.substring('/attachments/'.length)];
      if (content == null || r.headers['Authorization'] == null) {
        return errorResponse(404, 'not_found', '内容不存在');
      }
      return http.Response.bytes(content, 200);
    }
    if (path == '/conversations/$conversationId/read' && r.method == 'POST') {
      readCalls.add(bodyOf(r)['last_read_message_id'] as int);
      unread = 0;
      return http.Response('', 204);
    }
    if (path == '/auth/refresh' && r.method == 'POST') {
      return jsonResponse(loginJson('a2', 'r2'));
    }
    return errorResponse(404, 'not_found', '内容不存在');
  }
}

/// 很简单地解析 multipart：取出普通字段、file 的文件名和内容长度。
Map<String, String> _parseMultipart(http.Request r) {
  final boundary = RegExp('boundary=(.+)').firstMatch(r.headers['content-type']!)!.group(1)!;
  final body = latin1.decode(r.bodyBytes);
  final result = <String, String>{};
  for (final part in body.split('--$boundary')) {
    final split = part.indexOf('\r\n\r\n');
    if (split < 0) continue;
    final headers = part.substring(0, split);
    final content = part.substring(split + 4, part.length - 2); // 去掉结尾的 \r\n
    final name = RegExp('name="([^"]+)"').firstMatch(headers)!.group(1)!;
    final filename = RegExp('filename="([^"]*)"').firstMatch(headers)?.group(1);
    if (filename != null) {
      result['filename'] = utf8.decode(latin1.encode(filename));
      result['length'] = '${content.length}';
    } else {
      result[name] = content;
    }
  }
  return result;
}

class FakeSocket implements ChatSocket {
  final _controller = StreamController<dynamic>();
  final List<String> sent = [];
  bool closedByClient = false;
  int? _closeCode;

  @override
  Stream<dynamic> get stream => _controller.stream;

  @override
  void send(String data) => sent.add(data);

  @override
  Future<void> close() async {
    closedByClient = true;
    if (!_controller.isClosed) await _controller.close();
  }

  @override
  int? get closeCode => _closeCode;

  void push(Map<String, dynamic> json) => _controller.add(jsonEncode(json));

  /// 服务端关闭连接。
  void serverClose([int? code]) {
    _closeCode = code;
    _controller.close();
  }
}

/// 记录每次连接，可以让连接失败。
class FakeConnector {
  final List<Uri> uris = [];
  final List<FakeSocket> sockets = [];
  bool fail = false;

  FakeSocket get last => sockets.last;

  Future<ChatSocket> call(Uri uri) async {
    uris.add(uri);
    if (fail) throw const SocketUnavailable();
    final s = FakeSocket();
    sockets.add(s);
    return s;
  }
}

class SocketUnavailable implements Exception {
  const SocketUnavailable();
}

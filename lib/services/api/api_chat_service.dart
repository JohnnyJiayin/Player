import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../../models/auth_user.dart';
import '../../models/chat_message.dart';
import '../auth_service.dart';
import '../chat_service.dart';
import 'api_client.dart';
import 'chat_socket.dart';

/// 连后端的客服聊天（接口约定 6.3、6.4）。
///
/// - 登录后：取自己的会话、最近 30 条消息，连 WebSocket；退出后：清空消息、未读归零、断开
/// - 发送：本机先生成 client_msg_id，消息以“发送中”出现；成功变“已发送”，失败变“失败”，
///   重发用同一个 client_msg_id（服务端去重，不会重复）
/// - 列表按 client_msg_id 区分消息，WebSocket 回显的同一条消息只会更新，不会多出一条
/// - WebSocket 断开后按 1、2、4、8…30 秒退避重连，连上后补拉断开期间的消息
/// - 关闭码 4401（访问令牌无效）时先刷新令牌再连
class ApiChatService implements ChatService {
  ApiChatService(
    this._client,
    this._auth, {
    ChatSocketConnector? connect,
    Uuid? uuid,
    this.pingInterval = const Duration(seconds: 25),
    this.maxBackoff = const Duration(seconds: 30),
  })  : _connector = connect ?? connectWebSocket,
        _uuid = uuid ?? const Uuid() {
    _authSub = _auth.userStream.listen(_onUser);
    final user = _auth.currentUser;
    if (user != null) _onUser(user);
  }

  static const pageSize = 30;

  /// 重连后补拉消息时每页条数（接口上限）和最多页数。
  static const _catchUpPageSize = 50;
  static const _catchUpMaxPages = 5;

  static const wsUnauthorized = 4401;

  final ApiClient _client;
  final AuthService _auth;
  final ChatSocketConnector _connector;
  final Uuid _uuid;
  final Duration pingInterval;
  final Duration maxBackoff;

  late final StreamSubscription<AuthUser?> _authSub;
  final _messagesController = StreamController<List<ChatMessage>>.broadcast();
  final _unreadController = StreamController<int>.broadcast();

  /// 每次登录/退出加一；异步操作回来时代数不对就丢弃结果。
  int _generation = 0;
  String? _userId;
  String? _conversationId;

  List<ChatMessage> _messages = const [];
  int _unread = 0;
  bool _hasMore = false;
  bool _loadingHistory = false;
  int _lastReadSent = 0;

  ChatSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _authRetried = false;
  bool _disposed = false;

  @override
  List<ChatMessage> get messages => _messages;

  @override
  int get unreadCount => _unread;

  @override
  Stream<List<ChatMessage>> get messagesStream => _messagesController.stream;

  @override
  Stream<int> get unreadCountStream => _unreadController.stream;

  @override
  bool get hasMoreHistory => _hasMore;

  @override
  bool get isLoadingHistory => _loadingHistory;

  // ---------------------------------------------------------------- 登录状态

  void _onUser(AuthUser? user) {
    if (_disposed) return;
    if (user?.id == _userId) return; // 刷新令牌也会通知，同一个人不用重来
    _stop(notify: true);
    if (user == null) return;
    _userId = user.id;
    final gen = _generation;
    unawaited(_syncLatest(gen));
    unawaited(_connect(gen));
  }

  void _stop({required bool notify}) {
    _generation++;
    _userId = null;
    _conversationId = null;
    _lastReadSent = 0;
    _reconnectAttempt = 0;
    _authRetried = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeSocket();
    final hadState = _messages.isNotEmpty || _unread != 0 || _hasMore || _loadingHistory;
    _messages = const [];
    _hasMore = false;
    _loadingHistory = false;
    _unread = 0;
    if (notify && hadState) {
      _emitMessages();
      _unreadController.add(0);
    }
  }

  // ---------------------------------------------------------------- 拉消息

  Future<String> _ensureConversation(int gen) async {
    final existing = _conversationId;
    if (existing != null) return existing;
    final json = await _client.get('/conversations/mine') as Map<String, dynamic>;
    _checkGeneration(gen);
    _conversationId = json['id'] as String;
    _setUnread(json['unread_count'] as int);
    return _conversationId!;
  }

  /// 首次进入和每次重连后调用：取会话和未读数，再取最新的消息，补上断开期间漏掉的。
  Future<void> _syncLatest(int gen) async {
    try {
      final hadConversation = _conversationId != null;
      final id = await _ensureConversation(gen);
      if (hadConversation) {
        final conv = await _client.get('/conversations/mine') as Map<String, dynamic>;
        _checkGeneration(gen);
        _setUnread(conv['unread_count'] as int);
      }

      final known = _newestServerId;
      final limit = known == null ? pageSize : _catchUpPageSize;
      final fetched = <ChatMessage>[];
      String? before;
      var hasMore = false;
      var overlapped = known == null;
      for (var page = 0; page < _catchUpMaxPages; page++) {
        final json = await _client.get('/conversations/$id/messages', query: {
          'limit': '$limit',
          'before_id': ?before,
        }) as Map<String, dynamic>;
        _checkGeneration(gen);
        final batch = _parseMessages(json['messages']);
        fetched.insertAll(0, batch);
        hasMore = json['has_more'] as bool;
        if (known == null || batch.isEmpty || !hasMore) {
          overlapped = true;
          break;
        }
        if (_serverIdOf(batch.first)! <= known) {
          overlapped = true;
          break;
        }
        before = batch.first.serverId;
      }

      if (known == null || !overlapped) {
        // 第一次加载，或断开太久补不上：直接换成最新的这几页（保留本机还没发出去的）。
        _messages = _ordered([...fetched, ..._messages.where((m) => m.serverId == null)]);
        _hasMore = hasMore;
      } else {
        _merge(fetched);
      }
      _emitMessages();
    } on _Stale {
      return;
    } on ApiException {
      // 网络不通等：WebSocket 重连成功后会再补拉。
    }
  }

  @override
  Future<void> loadOlder() async {
    final id = _conversationId;
    final oldest = _messages.where((m) => m.serverId != null).firstOrNull;
    if (_loadingHistory || !_hasMore || id == null || oldest == null) return;
    final gen = _generation;
    _loadingHistory = true;
    _emitMessages();
    try {
      final json = await _client.get('/conversations/$id/messages', query: {
        'limit': '$pageSize',
        'before_id': oldest.serverId!,
      }) as Map<String, dynamic>;
      _checkGeneration(gen);
      _merge(_parseMessages(json['messages']));
      _hasMore = json['has_more'] as bool;
    } on _Stale {
      return;
    } on ApiException {
      // 失败就停在这里，下次滑到顶部再试。
    }
    _loadingHistory = false;
    _emitMessages();
  }

  // ---------------------------------------------------------------- 发送

  @override
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _userId == null) return;
    final message = ChatMessage(
      id: _uuid.v4(),
      text: trimmed,
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
    );
    _messages = [..._messages, message];
    _emitMessages();
    await _deliver(message);
  }

  @override
  Future<void> resendMessage(String messageId) async {
    final i = _indexOf(messageId);
    if (i < 0 || _messages[i].status != MessageStatus.failed) return;
    final message = _messages[i].copyWith(status: MessageStatus.sending);
    _replaceAt(i, message);
    _emitMessages();
    await _deliver(message);
  }

  Future<void> _deliver(ChatMessage message) async {
    final gen = _generation;
    try {
      final id = await _ensureConversation(gen);
      final json = await _client.post('/conversations/$id/messages', body: {
        'client_msg_id': message.id,
        'text': message.text,
      }) as Map<String, dynamic>;
      _checkGeneration(gen);
      _merge([_parseMessage(json)]);
      _emitMessages();
    } on _Stale {
      return;
    } on ApiException {
      if (gen != _generation) return;
      final i = _indexOf(message.id);
      if (i >= 0 && _messages[i].status == MessageStatus.sending) {
        _replaceAt(i, _messages[i].copyWith(status: MessageStatus.failed));
        _emitMessages();
      }
    }
  }

  // ---------------------------------------------------------------- 已读

  @override
  void markAllRead() {
    if (_unread != 0) _setUnread(0);
    final id = _conversationId;
    final newest = _newestServerId;
    if (id == null || newest == null || newest <= _lastReadSent) return;
    _lastReadSent = newest;
    unawaited(_client
        .post('/conversations/$id/read', body: {'last_read_message_id': newest})
        .then<void>((_) {}, onError: (Object e) {
      if (e is ApiException && _lastReadSent == newest) _lastReadSent = 0;
    }));
  }

  void _setUnread(int count) {
    if (count == _unread) return;
    _unread = count;
    _unreadController.add(count);
  }

  // ---------------------------------------------------------------- WebSocket

  Future<void> _connect(int gen) async {
    if (gen != _generation || _disposed) return;
    final token = _client.session?.accessToken;
    if (token == null) return;
    final ChatSocket socket;
    try {
      socket = await _connector(_client.webSocketUri('/ws', token));
    } catch (_) {
      _scheduleReconnect(gen);
      return;
    }
    if (gen != _generation || _disposed) {
      unawaited(socket.close());
      return;
    }
    _socket = socket;
    _socketSub = socket.stream.listen(
      (data) => _onFrame(gen, data),
      onError: (Object _) {},
      onDone: () => _onSocketDone(gen, socket),
    );
    _pingTimer = Timer.periodic(pingInterval, (_) => _sendPing(socket));
    // 连上之后再拉一次：补上连接建立前（或断开期间）漏掉的消息。
    unawaited(_syncLatest(gen));
  }

  void _sendPing(ChatSocket socket) {
    try {
      socket.send(jsonEncode({'type': 'ping'}));
    } catch (_) {
      // 连接已断，onDone 会处理重连。
    }
  }

  void _onFrame(int gen, dynamic data) {
    if (gen != _generation || data is! String) return;
    // 收到服务端的帧说明这次连接确实可用。
    _reconnectAttempt = 0;
    _authRetried = false;
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (json['type']) {
      case 'message.created':
        final message = json['message'] as Map<String, dynamic>;
        if (_conversationId != null && message['conversation_id'] != _conversationId) return;
        _merge([_parseMessage(message)]);
        _emitMessages();
      case 'unread.updated':
        if (json['conversation_id'] == _conversationId) {
          _setUnread(json['unread_count'] as int);
        }
      default:
        break; // pong 等
    }
  }

  Future<void> _onSocketDone(int gen, ChatSocket socket) async {
    if (identical(_socket, socket)) {
      _pingTimer?.cancel();
      _pingTimer = null;
      _socketSub = null;
      _socket = null;
    }
    if (gen != _generation || _disposed) return;

    if (socket.closeCode == wsUnauthorized && !_authRetried) {
      _authRetried = true;
      try {
        // 刷新失败（刷新令牌无效）时 ApiClient 会清掉登录状态，_onUser 收到 null 后停下。
        if (!await _client.refresh()) return;
      } on ApiException {
        _scheduleReconnect(gen);
        return;
      }
      await _connect(gen);
      return;
    }
    _scheduleReconnect(gen);
  }

  void _scheduleReconnect(int gen) {
    if (gen != _generation || _disposed) return;
    final seconds = min(maxBackoff.inSeconds, 1 << min(_reconnectAttempt, 10));
    _reconnectAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: seconds), () => _connect(gen));
  }

  void _closeSocket() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _socketSub?.cancel();
    _socketSub = null;
    final s = _socket;
    _socket = null;
    if (s != null) unawaited(s.close());
  }

  // ---------------------------------------------------------------- 列表

  ChatMessage _parseMessage(Map<String, dynamic> json) => ChatMessage(
        id: json['client_msg_id'] as String,
        serverId: json['id'] as String,
        text: json['text'] as String,
        isFromMe: json['sender_id'] == _userId,
        timestamp: DateTime.parse(json['created_at'] as String).toLocal(),
      );

  List<ChatMessage> _parseMessages(Object? list) => [
        for (final m in (list as List<dynamic>)) _parseMessage(m as Map<String, dynamic>),
      ];

  /// 按 client_msg_id 合并：已有的更新（发送中 → 已发送），没有的插进去。
  void _merge(List<ChatMessage> incoming) {
    final byId = {for (final m in _messages) m.id: m};
    for (final m in incoming) {
      byId[m.id] = m;
    }
    _messages = _ordered(byId.values);
  }

  /// 服务端确认过的按服务端 id 排序；还没发出去的保持原顺序放在最后。
  static List<ChatMessage> _ordered(Iterable<ChatMessage> all) {
    final confirmed = all.where((m) => m.serverId != null).toList()
      ..sort((a, b) => _serverIdOf(a)!.compareTo(_serverIdOf(b)!));
    return List.unmodifiable([...confirmed, ...all.where((m) => m.serverId == null)]);
  }

  static int? _serverIdOf(ChatMessage m) => m.serverId == null ? null : int.parse(m.serverId!);

  int? get _newestServerId {
    for (var i = _messages.length - 1; i >= 0; i--) {
      final id = _serverIdOf(_messages[i]);
      if (id != null) return id;
    }
    return null;
  }

  int _indexOf(String id) => _messages.indexWhere((m) => m.id == id);

  void _replaceAt(int i, ChatMessage m) {
    final copy = [..._messages];
    copy[i] = m;
    _messages = List.unmodifiable(copy);
  }

  void _checkGeneration(int gen) {
    if (gen != _generation || _disposed) throw const _Stale();
  }

  void _emitMessages() {
    if (!_disposed) _messagesController.add(_messages);
  }

  @override
  void dispose() {
    _disposed = true;
    _authSub.cancel();
    _stop(notify: false);
    _messagesController.close();
    _unreadController.close();
  }
}

/// 登录状态已经变了，这次异步操作的结果作废。
class _Stale implements Exception {
  const _Stale();
}

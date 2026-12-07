import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../models/auth_user.dart';
import '../../models/chat_message.dart';
import '../../models/conversation_summary.dart';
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
/// - WebSocket 断开后按 1、2、4、8…30 秒退避重连，连上后补拉断开期间的消息（N-04）
/// - 心跳发出去之后到下一次心跳还没收到任何回应，就当连接已经断了，重新连（N-04）
/// - 关闭码 4401（访问令牌无效）时先刷新令牌再连
///
/// 图片 / 文件（U-05）：先上传（显示进度）拿到附件 id，再发一条带 attachment_id 的消息。
/// 上传失败或发送失败都标成“失败”，重发时已经传完的不再传。别人发的附件第一次显示 / 打开时下载，
/// 存在本机缓存目录里；退出登录时清掉。
///
/// 管理员（M-01 ~ M-03）：登录后取会话列表；WebSocket 上所有会话的新消息、未读数都会推过来，
/// 用来更新列表。打开过的会话各自保留消息（包括发送失败的），再次打开时先显示再补拉。
class ApiChatService implements ChatService {
  ApiChatService(
    this._client,
    this._auth, {
    ChatSocketConnector? connect,
    Uuid? uuid,
    this.pingInterval = const Duration(seconds: 25),
    this.maxBackoff = const Duration(seconds: 30),
    Future<Directory> Function()? cacheDirectory,
  })  : _connector = connect ?? connectWebSocket,
        _uuid = uuid ?? const Uuid(),
        _cacheDirectory = cacheDirectory ?? getTemporaryDirectory {
    _authSub = _auth.userStream.listen(_onUser);
    final user = _auth.currentUser;
    if (user != null) _onUser(user);
  }

  static const pageSize = 30;

  /// 管理员会话列表每页条数。
  static const conversationPageSize = 50;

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
  final Future<Directory> Function() _cacheDirectory;

  /// 正在下载的附件，按附件 id：同一个附件同时只下载一次。
  final Map<String, Future<String>> _downloads = {};

  late final StreamSubscription<AuthUser?> _authSub;
  final _messagesController = StreamController<List<ChatMessage>>.broadcast();
  final _unreadController = StreamController<int>.broadcast();
  final _conversationsController = StreamController<List<ConversationSummary>>.broadcast();
  final _deletedController = StreamController<String>.broadcast();

  /// 每次登录/退出加一；异步操作回来时代数不对就丢弃结果。
  int _generation = 0;
  String? _userId;
  bool _isAdmin = false;

  /// 当前会话：普通用户是自己的会话（登录后一直有），管理员是打开的那个（没打开时为 null）。
  _Thread? _active;

  /// 管理员打开过的会话，按会话 id。
  final Map<String, _Thread> _threads = {};

  /// 上一次通知出去的未读数。
  int _unread = 0;

  List<ConversationSummary> _conversations = const [];
  bool _hasMoreConversations = false;
  bool _loadingConversations = false;
  final Set<String> _fetchingSummaries = {};

  ChatSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _pingTimer;
  bool _awaitingPong = false;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _authRetried = false;
  bool _disposed = false;

  @override
  List<ChatMessage> get messages => _active?.messages ?? const [];

  @override
  int get unreadCount => _unread;

  @override
  Stream<List<ChatMessage>> get messagesStream => _messagesController.stream;

  @override
  Stream<int> get unreadCountStream => _unreadController.stream;

  @override
  bool get hasMoreHistory => _active?.hasMore ?? false;

  @override
  bool get isLoadingHistory => _active?.loadingHistory ?? false;

  @override
  List<ConversationSummary> get conversations => _conversations;

  @override
  Stream<List<ConversationSummary>> get conversationsStream => _conversationsController.stream;

  @override
  bool get hasMoreConversations => _hasMoreConversations;

  @override
  Stream<String> get conversationDeletedStream => _deletedController.stream;

  // ---------------------------------------------------------------- 登录状态

  void _onUser(AuthUser? user) {
    if (_disposed) return;
    if (user?.id == _userId) return; // 刷新令牌也会通知，同一个人不用重来
    _stop(notify: true);
    if (user == null) return;
    _userId = user.id;
    _isAdmin = user.isAdmin;
    if (!_isAdmin) _active = _Thread();
    final gen = _generation;
    unawaited(_syncLatest(gen));
    unawaited(_connect(gen));
  }

  void _stop({required bool notify}) {
    _generation++;
    // 退出登录（或换了账号）：上一个账号聊天里的图片和文件不留在手机上。
    if (_userId != null) unawaited(_clearAttachmentCache());
    _downloads.clear();
    _userId = null;
    _isAdmin = false;
    _reconnectAttempt = 0;
    _authRetried = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeSocket();
    final hadMessages = _active != null;
    final hadConversations = _conversations.isNotEmpty || _hasMoreConversations;
    _active = null;
    _threads.clear();
    _conversations = const [];
    _hasMoreConversations = false;
    _loadingConversations = false;
    _fetchingSummaries.clear();
    if (!notify) return;
    if (hadMessages) _emitMessages();
    if (hadConversations) _conversationsController.add(_conversations);
    _setUnread(0);
  }

  // ---------------------------------------------------------------- 拉消息

  /// 会话 id。普通用户的要先问后端（没有就创建），顺带拿到未读数。
  Future<String> _threadId(_Thread t, int gen) async {
    final existing = t.id;
    if (existing != null) return existing;
    final json = await _client.get('/conversations/mine') as Map<String, dynamic>;
    _checkGeneration(gen);
    t.id = json['id'] as String;
    _setUnread(json['unread_count'] as int);
    return t.id!;
  }

  /// 首次进入和每次重连后调用：更新未读数（管理员是整个会话列表），
  /// 再取当前会话最新的消息，补上断开期间漏掉的。
  Future<void> _syncLatest(int gen) async {
    final t = _active;
    try {
      if (_isAdmin) {
        await _loadConversations(gen, reset: true);
        _checkGeneration(gen);
      } else if (t != null && t.id != null) {
        final conv = await _client.get('/conversations/mine') as Map<String, dynamic>;
        _checkGeneration(gen);
        _setUnread(conv['unread_count'] as int);
      }
    } on _Stale {
      return;
    } on ApiException {
      // 网络不通等：WebSocket 重连成功后会再补拉。
      return;
    }
    // 管理员在拉会话列表的时候可能已经换了会话，以现在打开的为准。
    final current = _active;
    if (current != null) await _syncThread(current, gen);
  }

  /// 取一个会话最新的消息，和本机已有的接上。
  Future<void> _syncThread(_Thread t, int gen) async {
    try {
      final id = await _threadId(t, gen);
      final known = t.newestServerId;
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
        t.messages = _ordered([...fetched, ...t.messages.where((m) => m.serverId == null)]);
        t.hasMore = hasMore;
      } else {
        t.merge(fetched);
      }
      _emitMessages(t);
    } on _Stale {
      return;
    } on ApiException {
      // 网络不通等：WebSocket 重连成功后会再补拉。
    }
  }

  @override
  Future<void> loadOlder() async {
    final t = _active;
    if (t == null) return;
    final id = t.id;
    final oldest = t.messages.where((m) => m.serverId != null).firstOrNull;
    if (t.loadingHistory || !t.hasMore || id == null || oldest == null) return;
    final gen = _generation;
    t.loadingHistory = true;
    _emitMessages(t);
    try {
      final json = await _client.get('/conversations/$id/messages', query: {
        'limit': '$pageSize',
        'before_id': oldest.serverId!,
      }) as Map<String, dynamic>;
      _checkGeneration(gen);
      t.merge(_parseMessages(json['messages']));
      t.hasMore = json['has_more'] as bool;
    } on _Stale {
      return;
    } on ApiException {
      // 失败就停在这里，下次滑到顶部再试。
    }
    t.loadingHistory = false;
    _emitMessages(t);
  }

  // ---------------------------------------------------------------- 发送

  @override
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    final t = _active;
    if (trimmed.isEmpty || _userId == null || t == null) return;
    final message = ChatMessage(
      id: _uuid.v4(),
      text: trimmed,
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
    );
    t.messages = List.unmodifiable([...t.messages, message]);
    _emitMessages(t);
    await _deliver(t, message);
  }

  @override
  Future<void> sendAttachment(ChatAttachment attachment) async {
    final t = _active;
    if (_userId == null || t == null || attachment.localPath == null) return;
    final message = ChatMessage(
      id: _uuid.v4(),
      text: '',
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
      attachment: attachment.copyWith(),
    );
    t.messages = List.unmodifiable([...t.messages, message]);
    _emitMessages(t);
    await _deliver(t, message);
  }

  @override
  Future<void> resendMessage(String messageId) async {
    final t = _active;
    if (t == null) return;
    final i = t.indexOf(messageId);
    if (i < 0 || t.messages[i].status != MessageStatus.failed) return;
    final message = t.messages[i].copyWith(status: MessageStatus.sending);
    t.replaceAt(i, message);
    _emitMessages(t);
    await _deliver(t, message);
  }

  Future<void> _deliver(_Thread t, ChatMessage message) async {
    final gen = _generation;
    try {
      final id = await _threadId(t, gen);
      var attachment = message.attachment;
      if (attachment != null && attachment.id == null) {
        attachment = await _upload(t, id, message, gen);
      }
      final json = await _client.post('/conversations/$id/messages', body: {
        'client_msg_id': message.id,
        if (attachment == null) 'text': message.text else 'attachment_id': attachment.id,
      }) as Map<String, dynamic>;
      _checkGeneration(gen);
      t.merge([_parseMessage(json)]);
      _emitMessages(t);
      // WebSocket 断着的时候收不到回显，会话列表靠这里更新。
      if (_isAdmin) _onSummaryMessage(gen, json);
    } on _Stale {
      return;
    } on Exception catch (e) {
      // 网络、接口错误，或者要发的文件在本机已经找不到了。
      if (e is! ApiException && e is! FileSystemException) rethrow;
      if (gen != _generation) return;
      // 发送失败的消息留在列表里，标成“失败”，可以重发（N-04）。
      final i = t.indexOf(message.id);
      if (i >= 0 && t.messages[i].status == MessageStatus.sending) {
        t.replaceAt(i, t.messages[i].copyWith(status: MessageStatus.failed));
        _emitMessages(t);
      }
    }
  }

  /// 上传消息里的附件，返回带 id 的附件（同时更新列表里的这条消息）。
  Future<ChatAttachment> _upload(_Thread t, String conversationId, ChatMessage message, int gen) async {
    final a = message.attachment!;
    final json = await _client.upload(
      '/conversations/$conversationId/attachments',
      filePath: a.localPath!,
      filename: a.filename,
      fields: {
        'kind': a.isImage ? 'image' : 'file',
        if (a.width != null) 'width': '${a.width}',
        if (a.height != null) 'height': '${a.height}',
      },
      onProgress: (p) => _setUploadProgress(t, message.id, p, gen),
    ) as Map<String, dynamic>;
    _checkGeneration(gen);
    final uploaded = a.copyWith(id: json['id'] as String);
    final i = t.indexOf(message.id);
    if (i >= 0) {
      t.replaceAt(i, t.messages[i].copyWith(attachment: uploaded, uploadProgress: 1));
      _emitMessages(t);
    }
    return uploaded;
  }

  /// 上传进度每涨 1% 才通知一次界面。
  void _setUploadProgress(_Thread t, String messageId, double progress, int gen) {
    if (gen != _generation) return;
    final i = t.indexOf(messageId);
    if (i < 0) return;
    final m = t.messages[i];
    if (m.status != MessageStatus.sending) return;
    if (progress < 1 && progress - m.uploadProgress < 0.01) return;
    t.replaceAt(i, m.copyWith(uploadProgress: progress));
    _emitMessages(t);
  }

  // ---------------------------------------------------------------- 附件下载

  @override
  Future<String> loadAttachment(ChatAttachment attachment) async {
    final local = attachment.localPath;
    if (local != null && await File(local).exists()) return local;
    final id = attachment.id;
    if (id == null) throw const FileSystemException('附件还没有上传');
    final pending = _downloads[id];
    if (pending != null) return pending;
    final download = _download(id, attachment.filename);
    _downloads[id] = download;
    try {
      return await download;
    } catch (_) {
      // 失败的不留在表里，下次再试。
      if (identical(_downloads[id], download)) _downloads.remove(id);
      rethrow;
    }
  }

  /// 下载到缓存目录：chat_attachments/<附件 id>/<文件名>。已经下载过的直接用。
  Future<String> _download(String id, String filename) async {
    final dir = Directory('${(await _cacheDirectory()).path}/$_cacheFolder/$id');
    final file = File('${dir.path}/${_safeFilename(filename)}');
    if (await file.exists()) return file.path;
    final bytes = await _client.download('/attachments/$id');
    await dir.create(recursive: true);
    // 先写临时文件再改名：写到一半被打断时不会留下不完整的“缓存”。
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
    return file.path;
  }

  static const _cacheFolder = 'chat_attachments';

  static String _safeFilename(String name) {
    final cleaned = name.replaceAll(RegExp(r'[/\\:\x00]'), '_').trim();
    return cleaned.isEmpty || cleaned == '.' || cleaned == '..' ? 'file' : cleaned;
  }

  Future<void> _clearAttachmentCache() async {
    try {
      final dir = Directory('${(await _cacheDirectory()).path}/$_cacheFolder');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // 清不掉就算了，下次退出再清。
    }
  }

  // ---------------------------------------------------------------- 已读

  @override
  void markAllRead() {
    final t = _active;
    if (t == null) return;
    final id = t.id;
    if (_isAdmin) {
      if (id != null) _updateSummary(id, (s) => s.copyWith(unreadCount: 0));
    } else {
      _setUnread(0);
    }
    final newest = t.newestServerId;
    if (id == null || newest == null || newest <= t.lastReadSent) return;
    t.lastReadSent = newest;
    unawaited(_client
        .post('/conversations/$id/read', body: {'last_read_message_id': newest})
        .then<void>((_) {}, onError: (Object e) {
      if (e is ApiException && t.lastReadSent == newest) t.lastReadSent = 0;
    }));
  }

  void _setUnread(int count) {
    if (count == _unread) return;
    _unread = count;
    if (!_disposed) _unreadController.add(count);
  }

  // ---------------------------------------------------------------- 管理员：会话列表

  @override
  Future<void> refreshConversations() => _loadConversations(_generation, reset: true);

  @override
  Future<void> loadMoreConversations() async {
    if (!_hasMoreConversations) return;
    await _loadConversations(_generation, reset: false);
  }

  Future<void> _loadConversations(int gen, {required bool reset}) async {
    if (!_isAdmin || _loadingConversations) return;
    _loadingConversations = true;
    try {
      final before = reset ? null : _conversations.lastOrNull?.lastMessageAt;
      final json = await _client.get('/conversations', query: {
        'limit': '$conversationPageSize',
        'before': ?before?.toUtc().toIso8601String(),
      }) as Map<String, dynamic>;
      _checkGeneration(gen);
      final page = [
        for (final c in json['conversations'] as List<dynamic>)
          _parseSummary(c as Map<String, dynamic>),
      ];
      final byId = {
        if (!reset)
          for (final c in _conversations) c.id: c,
        for (final c in page) c.id: c,
      };
      _hasMoreConversations = json['has_more'] as bool;
      _setConversations(byId.values);
    } on _Stale {
      return;
    } on ApiException {
      // 网络不通：保留现有列表，重连或下拉刷新时再拉。
    }
    _loadingConversations = false;
  }

  @override
  Future<void> openConversation(String conversationId) async {
    if (!_isAdmin || _userId == null) return;
    final t = _threads.putIfAbsent(conversationId, () => _Thread(id: conversationId));
    _active = t;
    _emitMessages(t);
    await _syncThread(t, _generation);
  }

  @override
  void closeConversation() {
    if (_isAdmin) _active = null;
  }

  /// 会话里有新消息：更新列表里这一行的摘要和时间；列表里没有的会话去后端取。
  void _onSummaryMessage(int gen, Map<String, dynamic> message) {
    final id = message['conversation_id'] as String;
    final at = DateTime.parse(message['created_at'] as String).toLocal();
    final known = _updateSummary(id, (s) {
      final last = s.lastMessageAt;
      if (last != null && last.isAfter(at)) return s;
      return s.copyWith(lastMessageText: _parseMessage(message).preview, lastMessageAt: at);
    });
    if (!known) unawaited(_fetchSummary(gen, id));
  }

  Future<void> _fetchSummary(int gen, String id) async {
    if (!_fetchingSummaries.add(id)) return;
    try {
      final json = await _client.get('/conversations/$id') as Map<String, dynamic>;
      _checkGeneration(gen);
      final summary = _parseSummary(json);
      _setConversations([..._conversations.where((c) => c.id != id), summary]);
    } on _Stale {
      return;
    } on ApiException {
      // 下次刷新列表时会出现。
    }
    _fetchingSummaries.remove(id);
  }

  /// 改列表里的一行；列表里没有这个会话时返回 false。
  bool _updateSummary(String id, ConversationSummary Function(ConversationSummary) change) {
    final i = _conversations.indexWhere((c) => c.id == id);
    if (i < 0) return false;
    final updated = change(_conversations[i]);
    if (updated != _conversations[i]) {
      _setConversations([
        for (final c in _conversations) c.id == id ? updated : c,
      ]);
    }
    return true;
  }

  /// 按最新消息时间从新到旧排好，通知界面；未读总数跟着更新。
  void _setConversations(Iterable<ConversationSummary> all) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final sorted = all.toList()
      ..sort((a, b) => (b.lastMessageAt ?? epoch).compareTo(a.lastMessageAt ?? epoch));
    _conversations = List.unmodifiable(sorted);
    if (!_disposed) _conversationsController.add(_conversations);
    _setUnread(_conversations.fold(0, (sum, c) => sum + c.unreadCount));
  }

  ConversationSummary _parseSummary(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>;
    final last = json['last_message'] as Map<String, dynamic>?;
    final at = json['last_message_at'] as String?;
    return ConversationSummary(
      id: json['id'] as String,
      userName: user['display_name'] as String,
      phoneMasked: user['phone_masked'] as String?,
      unreadCount: json['unread_count'] as int,
      lastMessageText: last == null ? null : _parseMessage(last).preview,
      lastMessageAt: at == null ? null : DateTime.parse(at).toLocal(),
    );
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
    _awaitingPong = false;
    _pingTimer = Timer.periodic(pingInterval, (_) => _heartbeat(gen, socket));
    // 连上之后再拉一次：补上连接建立前（或断开期间）漏掉的消息。
    unawaited(_syncLatest(gen));
  }

  /// 定时发心跳。上一次心跳到现在什么都没收到，说明连接已经不通了
  /// （比如网络悄悄断了，系统还没通知），关掉重连。
  void _heartbeat(int gen, ChatSocket socket) {
    if (!identical(_socket, socket)) return;
    if (_awaitingPong) {
      _closeSocket();
      _scheduleReconnect(gen);
      return;
    }
    _awaitingPong = true;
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
    _awaitingPong = false;
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(data) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (json['type']) {
      case 'message.created':
        final message = json['message'] as Map<String, dynamic>;
        final id = message['conversation_id'] as String;
        if (_isAdmin) {
          // 打开过的会话直接更新消息；没打开过的等打开时再拉。
          final t = _threads[id];
          if (t != null) {
            t.merge([_parseMessage(message)]);
            _emitMessages(t);
          }
          _onSummaryMessage(gen, message);
        } else {
          final t = _active;
          if (t == null || (t.id != null && t.id != id)) return;
          t.merge([_parseMessage(message)]);
          _emitMessages(t);
        }
      case 'unread.updated':
        final id = json['conversation_id'] as String;
        final count = json['unread_count'] as int;
        if (_isAdmin) {
          _updateSummary(id, (s) => s.copyWith(unreadCount: count));
        } else if (id == _active?.id) {
          _setUnread(count);
        }
      case 'conversation.deleted':
        // 用户注销了账号（L-07），会话和消息都没了。
        final id = json['conversation_id'] as String;
        if (!_isAdmin) return;
        _threads.remove(id);
        _setConversations(_conversations.where((c) => c.id != id));
        if (!_disposed) _deletedController.add(id);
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
    _awaitingPong = false;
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
        // 管理员共用同一个客服身份：别的管理员回的也算“我方”。
        isFromMe: _isAdmin ? json['sender_role'] == 'admin' : json['sender_id'] == _userId,
        timestamp: DateTime.parse(json['created_at'] as String).toLocal(),
        attachment: _parseAttachment(json['attachment']),
      );

  static ChatAttachment? _parseAttachment(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return ChatAttachment(
      id: json['id'] as String,
      kind: json['kind'] == 'image' ? AttachmentKind.image : AttachmentKind.file,
      filename: json['filename'] as String,
      size: json['size'] as int,
      contentType: json['content_type'] as String?,
      width: json['width'] as int?,
      height: json['height'] as int?,
    );
  }

  List<ChatMessage> _parseMessages(Object? list) => [
        for (final m in (list as List<dynamic>)) _parseMessage(m as Map<String, dynamic>),
      ];

  void _checkGeneration(int gen) {
    if (gen != _generation || _disposed) throw const _Stale();
  }

  /// 通知界面消息变了。传了 [t] 时，只有它是当前会话才通知。
  void _emitMessages([_Thread? t]) {
    if (_disposed) return;
    if (t != null && !identical(t, _active)) return;
    _messagesController.add(messages);
  }

  @override
  void dispose() {
    _disposed = true;
    _authSub.cancel();
    _stop(notify: false);
    _messagesController.close();
    _unreadController.close();
    _conversationsController.close();
    _deletedController.close();
  }
}

/// 一个会话在本机的状态。
class _Thread {
  _Thread({this.id});

  /// 会话 id；普通用户的要等第一次问过后端才知道。
  String? id;
  List<ChatMessage> messages = const [];
  bool hasMore = false;
  bool loadingHistory = false;

  /// 已经提交给后端的已读位置。
  int lastReadSent = 0;

  /// 按 client_msg_id 合并：已有的更新（发送中 → 已发送），没有的插进去。
  /// 自己发的图片 / 文件保留本机文件路径，不用再下载一遍。
  void merge(List<ChatMessage> incoming) {
    final byId = {for (final m in messages) m.id: m};
    for (final m in incoming) {
      final local = byId[m.id]?.attachment?.localPath;
      final a = m.attachment;
      byId[m.id] = local != null && a != null && a.localPath == null
          ? m.copyWith(attachment: a.copyWith(localPath: local))
          : m;
    }
    messages = _ordered(byId.values);
  }

  int? get newestServerId {
    for (var i = messages.length - 1; i >= 0; i--) {
      final id = _serverIdOf(messages[i]);
      if (id != null) return id;
    }
    return null;
  }

  int indexOf(String id) => messages.indexWhere((m) => m.id == id);

  void replaceAt(int i, ChatMessage m) {
    final copy = [...messages];
    copy[i] = m;
    messages = List.unmodifiable(copy);
  }
}

/// 服务端确认过的按服务端 id 排序；还没发出去的保持原顺序放在最后。
List<ChatMessage> _ordered(Iterable<ChatMessage> all) {
  final confirmed = all.where((m) => m.serverId != null).toList()
    ..sort((a, b) => _serverIdOf(a)!.compareTo(_serverIdOf(b)!));
  return List.unmodifiable([...confirmed, ...all.where((m) => m.serverId == null)]);
}

int? _serverIdOf(ChatMessage m) => m.serverId == null ? null : int.parse(m.serverId!);

/// 登录状态已经变了，这次异步操作的结果作废。
class _Stale implements Exception {
  const _Stale();
}

import 'dart:async';
import 'dart:math';

import '../models/auth_user.dart';
import '../models/chat_message.dart';
import '../models/conversation_summary.dart';
import 'auth_service.dart';
import 'chat_service.dart';

/// 不连后端时用的聊天。
///
/// 普通用户：预置几条历史消息；发送 1 秒后模拟客服自动回复。
/// 图片 / 文件不真的上传：用 [uploadDuration] 模拟上传进度，之后和文字消息一样。
/// 每次发送有 [failureRate] 的概率失败，用来演示"失败重发"。
/// 另有 [olderMessageCount] 条更早的消息，滑到顶部时每次加载 [pageSize] 条。
///
/// 管理员（传了 [auth]，并且登录的账号是管理员）：预置几个用户的会话，
/// 其中两个有未读；打开会话后可以回复，1 秒后模拟用户回一句。
class MockChatService implements ChatService {
  MockChatService({
    Random? random,
    AuthService? auth,
    this.failureRate = 0.2,
    this.olderMessageCount = 40,
    this.pageSize = 15,
    this.historyLatency = const Duration(milliseconds: 500),
    this.uploadDuration = const Duration(seconds: 1),
  }) : _random = random ?? Random() {
    final now = DateTime.now();
    _own = _buildOwnThread(now);
    for (final t in _buildAdminThreads(now)) {
      _adminThreads[t.id] = t;
    }
    if (auth != null) {
      _isAdmin = auth.currentUser?.isAdmin ?? false;
      _authSub = auth.userStream.listen(_onUser);
    }
  }

  final Random _random;

  /// 每次发送失败的概率（0–1）。
  final double failureRate;

  final int olderMessageCount;
  final int pageSize;
  final Duration historyLatency;

  /// 模拟上传一个附件要多久（分 10 步报进度）。
  final Duration uploadDuration;

  static const _sendLatency = Duration(milliseconds: 600);
  static const _replyDelay = Duration(seconds: 1);

  static const _supportReplies = [
    '收到，我们正在为您查询，请稍候。',
    '好的，请问您的播放器是什么型号？大概是什么时候开始出现这个问题的？',
    '建议在 App 中切换一次增益档位，再观察是否恢复正常。',
    '感谢您的反馈，我们已经记录，工程师会尽快跟进。',
  ];

  static const _userReplies = [
    '好的，我试一下。',
    '可以了，谢谢！',
    '还是不行，能再帮我看看吗？',
  ];

  /// 普通用户自己的会话。
  late final _MockThread _own;

  /// 管理员看到的会话，按会话 id。
  final Map<String, _MockThread> _adminThreads = {};

  /// 管理员当前打开的会话。
  _MockThread? _opened;

  bool _isAdmin = false;
  StreamSubscription<AuthUser?>? _authSub;
  int _replyIndex = 0;
  int _idSeq = 0;

  final _messagesController = StreamController<List<ChatMessage>>.broadcast();
  final _unreadController = StreamController<int>.broadcast();
  final _conversationsController = StreamController<List<ConversationSummary>>.broadcast();
  final _deletedController = StreamController<String>.broadcast();
  final Set<Timer> _timers = {};
  bool _disposed = false;

  _MockThread? get _active => _isAdmin ? _opened : _own;

  @override
  List<ChatMessage> get messages => List.unmodifiable(_active?.messages ?? const []);

  @override
  int get unreadCount =>
      _isAdmin ? _adminThreads.values.fold(0, (sum, t) => sum + t.unread) : _own.unread;

  @override
  Stream<List<ChatMessage>> get messagesStream => _messagesController.stream;

  @override
  Stream<int> get unreadCountStream => _unreadController.stream;

  @override
  bool get hasMoreHistory => _active?.older.isNotEmpty ?? false;

  @override
  bool get isLoadingHistory => _active?.loadingHistory ?? false;

  @override
  Future<void> loadOlder() async {
    final t = _active;
    if (t == null || t.loadingHistory || t.older.isEmpty || _disposed) return;
    t.loadingHistory = true;
    _emitMessages(t);
    final done = Completer<void>();
    _schedule(historyLatency, () {
      final start = max(0, t.older.length - pageSize);
      t.messages.insertAll(0, t.older.sublist(start));
      t.older.removeRange(start, t.older.length);
      t.loadingHistory = false;
      _emitMessages(t);
      done.complete();
    });
    return done.future;
  }

  @override
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    final t = _active;
    if (trimmed.isEmpty || t == null) return;
    final message = ChatMessage(
      id: _newId(),
      text: trimmed,
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
    );
    t.messages.add(message);
    _emitMessages(t);
    _deliver(t, message.id);
  }

  @override
  Future<void> sendAttachment(ChatAttachment attachment) async {
    final t = _active;
    if (t == null || attachment.localPath == null) return;
    final message = ChatMessage(
      id: _newId(),
      text: '',
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
      attachment: attachment,
    );
    t.messages.add(message);
    _emitMessages(t);
    _uploadThenDeliver(t, message.id);
  }

  @override
  Future<void> resendMessage(String messageId) async {
    final t = _active;
    if (t == null) return;
    final i = t.indexOf(messageId);
    if (i < 0 || t.messages[i].status != MessageStatus.failed) return;
    t.messages[i] = t.messages[i].copyWith(status: MessageStatus.sending);
    _emitMessages(t);
    if (t.messages[i].attachment?.id == null && t.messages[i].attachment != null) {
      _uploadThenDeliver(t, messageId);
    } else {
      _deliver(t, messageId);
    }
  }

  @override
  Future<String> loadAttachment(ChatAttachment attachment) async {
    final path = attachment.localPath;
    if (path == null) throw StateError('Mock 里只有自己发的附件有内容');
    return path;
  }

  @override
  void markAllRead() {
    final t = _active;
    if (t == null || t.unread == 0) return;
    t.unread = 0;
    _emitUnread();
    if (_isAdmin) _emitConversations();
  }

  // ---------------------------------------------------------------- 管理员

  @override
  List<ConversationSummary> get conversations {
    if (!_isAdmin) return const [];
    final list = [for (final t in _adminThreads.values) t.summary]
      ..sort((a, b) => b.lastMessageAt!.compareTo(a.lastMessageAt!));
    return List.unmodifiable(list);
  }

  @override
  Stream<List<ConversationSummary>> get conversationsStream => _conversationsController.stream;

  @override
  bool get hasMoreConversations => false;

  @override
  Future<void> loadMoreConversations() async {}

  @override
  Future<void> refreshConversations() async {
    if (_isAdmin) _emitConversations();
  }

  @override
  Future<void> openConversation(String conversationId) async {
    if (!_isAdmin) return;
    _opened = _adminThreads[conversationId];
    _emitMessages();
  }

  @override
  void closeConversation() => _opened = null;

  @override
  Stream<String> get conversationDeletedStream => _deletedController.stream;

  void _onUser(AuthUser? user) {
    final admin = user?.isAdmin ?? false;
    if (admin == _isAdmin) return;
    _isAdmin = admin;
    _opened = null;
    _emitMessages();
    _emitUnread();
    _emitConversations();
  }

  @override
  void dispose() {
    _disposed = true;
    _authSub?.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    _messagesController.close();
    _unreadController.close();
    _conversationsController.close();
    _deletedController.close();
  }

  // ---------------------------------------------------------------- 内部

  /// 600ms 后得到发送结果；成功的话，在发送 1 秒后对方自动回复。
  void _deliver(_MockThread t, String id) {
    _schedule(_sendLatency, () {
      final ok = _random.nextDouble() >= failureRate;
      final i = t.indexOf(id);
      if (i < 0) return;
      t.messages[i] =
          t.messages[i].copyWith(status: ok ? MessageStatus.sent : MessageStatus.failed);
      _emitMessages(t);
      if (ok) {
        if (t.isAdminSide) _emitConversations();
        _schedule(_replyDelay - _sendLatency, () => _autoReply(t));
      }
    });
  }

  /// 分 10 步报上传进度，传完给附件一个 id，再像文字消息一样发送。
  void _uploadThenDeliver(_MockThread t, String id) {
    const steps = 10;
    for (var step = 1; step <= steps; step++) {
      _schedule(uploadDuration * (step / steps), () {
        final i = t.indexOf(id);
        if (i < 0 || t.messages[i].status != MessageStatus.sending) return;
        final m = t.messages[i];
        t.messages[i] = step < steps
            ? m.copyWith(uploadProgress: step / steps)
            : m.copyWith(uploadProgress: 1, attachment: m.attachment!.copyWith(id: 'a$id'));
        _emitMessages(t);
        if (step == steps) _deliver(t, id);
      });
    }
  }

  void _autoReply(_MockThread t) {
    final replies = t.isAdminSide ? _userReplies : _supportReplies;
    t.messages.add(ChatMessage(
      id: _newId(),
      text: replies[_replyIndex++ % replies.length],
      isFromMe: false,
      timestamp: DateTime.now(),
    ));
    t.unread++;
    _emitMessages(t);
    _emitUnread();
    if (t.isAdminSide) _emitConversations();
  }

  void _schedule(Duration delay, void Function() action) {
    late final Timer timer;
    timer = Timer(delay, () {
      _timers.remove(timer);
      if (!_disposed) action();
    });
    _timers.add(timer);
  }

  String _newId() => 'm${DateTime.now().microsecondsSinceEpoch}_${_idSeq++}';

  /// 通知界面消息变了。传了 [t] 时，只有它是当前会话才通知。
  void _emitMessages([_MockThread? t]) {
    if (_disposed) return;
    if (t != null && !identical(t, _active)) return;
    _messagesController.add(messages);
  }

  void _emitUnread() {
    if (!_disposed) _unreadController.add(unreadCount);
  }

  void _emitConversations() {
    if (!_disposed) _conversationsController.add(conversations);
  }

  _MockThread _buildOwnThread(DateTime now) {
    final t = _MockThread(id: 'mine', userName: '我', unread: 1);
    final oldest = now.subtract(const Duration(days: 3));
    for (var i = 0; i < olderMessageCount; i++) {
      final fromMe = i.isOdd;
      t.older.add(ChatMessage(
        id: 'old$i',
        text: fromMe ? '历史消息 ${i + 1}：请问播放器怎么升级固件？' : '历史消息 ${i + 1}：您好，请在设置里检查更新。',
        isFromMe: fromMe,
        timestamp: oldest.add(Duration(minutes: i)),
      ));
    }
    t.messages.addAll([
      ChatMessage(
        id: 'h1',
        text: '您好，欢迎联系客服。请问有什么可以帮您？',
        isFromMe: false,
        timestamp: now.subtract(const Duration(days: 1, minutes: 12)),
      ),
      ChatMessage(
        id: 'h2',
        text: '播放器连接蓝牙后偶尔会断开，怎么处理？',
        isFromMe: true,
        timestamp: now.subtract(const Duration(days: 1, minutes: 10)),
      ),
      ChatMessage(
        id: 'h3',
        text: '建议先把固件升级到最新版本，并让手机与播放器保持在 10 米以内。如果仍有问题，可以长按电源键 8 秒重置蓝牙。',
        isFromMe: false,
        timestamp: now.subtract(const Duration(days: 1, minutes: 8)),
      ),
      ChatMessage(
        id: 'h4',
        text: '您好，之前反馈的断连问题是否已经解决？如有其他问题随时联系我们。',
        isFromMe: false,
        timestamp: now.subtract(const Duration(minutes: 25)),
      ),
    ]);
    return t;
  }

  /// 管理员演示用的三个会话（消息里 isFromMe 是从管理员这一侧看的）。
  List<_MockThread> _buildAdminThreads(DateTime now) {
    ChatMessage m(String id, String text, Duration ago, {bool fromAdmin = false}) => ChatMessage(
          id: id,
          text: text,
          isFromMe: fromAdmin,
          timestamp: now.subtract(ago),
        );
    return [
      _MockThread(id: 'c1', userName: '用户1234', phoneMasked: '138****1234', unread: 2)
        ..messages.addAll([
          m('c1-1', '你好，播放器连不上蓝牙了', const Duration(minutes: 6)),
          m('c1-2', '手机上显示已连接，但 App 里是离线', const Duration(minutes: 5)),
        ]),
      _MockThread(id: 'c2', userName: 'Apple 用户', unread: 1)
        ..messages.addAll([
          m('c2-1', '请问怎么升级固件？', const Duration(hours: 3, minutes: 2)),
          m('c2-2', '您好，请把播放器用 USB 连到电脑，按教程操作即可。', const Duration(hours: 3),
              fromAdmin: true),
          m('c2-3', '升级之后音量好像变小了', const Duration(hours: 2)),
        ]),
      _MockThread(id: 'c3', userName: '用户5678', phoneMasked: '139****5678')
        ..messages.addAll([
          m('c3-1', '增益档位 L 和 M 有什么区别？', const Duration(days: 2, minutes: 9)),
          m('c3-2', 'L 适合高灵敏度耳机，M 适合大多数耳机。', const Duration(days: 2, minutes: 5),
              fromAdmin: true),
          m('c3-3', '明白了，谢谢', const Duration(days: 2)),
        ]),
    ];
  }
}

/// 一个会话在 Mock 里的状态。
class _MockThread {
  _MockThread({required this.id, required this.userName, this.phoneMasked, this.unread = 0});

  final String id;
  final String userName;
  final String? phoneMasked;
  int unread;

  /// 已经显示出来的消息，按时间从旧到新。
  final List<ChatMessage> messages = [];

  /// 还没加载出来的更早消息，按时间从旧到新。
  final List<ChatMessage> older = [];
  bool loadingHistory = false;

  /// 是不是管理员看到的会话（'mine' 是普通用户自己的）。
  bool get isAdminSide => id != 'mine';

  int indexOf(String messageId) => messages.indexWhere((m) => m.id == messageId);

  /// 会话列表里的一行：最后一条发出去的或收到的消息（不算发送失败的）。
  ConversationSummary get summary {
    final last = messages.lastWhere(
      (m) => m.status == MessageStatus.sent,
      orElse: () => messages.first,
    );
    return ConversationSummary(
      id: id,
      userName: userName,
      phoneMasked: phoneMasked,
      unreadCount: unread,
      lastMessageText: last.preview,
      lastMessageAt: last.timestamp,
    );
  }
}

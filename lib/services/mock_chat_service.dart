import 'dart:async';
import 'dart:math';

import '../models/chat_message.dart';
import 'chat_service.dart';

/// 预置几条历史消息；发送 1 秒后模拟客服自动回复。
/// 每次发送有 [failureRate] 的概率失败，用来演示"失败重发"。
/// 另有 [olderMessageCount] 条更早的消息，滑到顶部时每次加载 [pageSize] 条。
class MockChatService implements ChatService {
  MockChatService({
    Random? random,
    this.failureRate = 0.2,
    this.olderMessageCount = 40,
    this.pageSize = 15,
    this.historyLatency = const Duration(milliseconds: 500),
  }) : _random = random ?? Random() {
    final now = DateTime.now();
    final oldest = now.subtract(const Duration(days: 3));
    for (var i = 0; i < olderMessageCount; i++) {
      final fromMe = i.isOdd;
      _older.add(ChatMessage(
        id: 'old$i',
        text: fromMe ? '历史消息 ${i + 1}：请问播放器怎么升级固件？' : '历史消息 ${i + 1}：您好，请在设置里检查更新。',
        isFromMe: fromMe,
        timestamp: oldest.add(Duration(minutes: i)),
      ));
    }
    _messages.addAll([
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
  }

  final Random _random;

  /// 每次发送失败的概率（0–1）。
  final double failureRate;

  final int olderMessageCount;
  final int pageSize;
  final Duration historyLatency;

  /// 还没加载出来的更早消息，按时间从旧到新。
  final List<ChatMessage> _older = [];
  bool _loadingHistory = false;

  static const _sendLatency = Duration(milliseconds: 600);
  static const _replyDelay = Duration(seconds: 1);

  static const _replies = [
    '收到，我们正在为您查询，请稍候。',
    '好的，请问您的播放器是什么型号？大概是什么时候开始出现这个问题的？',
    '建议在 App 中切换一次增益档位，再观察是否恢复正常。',
    '感谢您的反馈，我们已经记录，工程师会尽快跟进。',
  ];

  final List<ChatMessage> _messages = [];
  int _unread = 1;
  int _replyIndex = 0;
  int _idSeq = 0;

  final _messagesController = StreamController<List<ChatMessage>>.broadcast();
  final _unreadController = StreamController<int>.broadcast();
  final Set<Timer> _timers = {};
  bool _disposed = false;

  @override
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  @override
  int get unreadCount => _unread;

  @override
  Stream<List<ChatMessage>> get messagesStream => _messagesController.stream;

  @override
  Stream<int> get unreadCountStream => _unreadController.stream;

  @override
  bool get hasMoreHistory => _older.isNotEmpty;

  @override
  bool get isLoadingHistory => _loadingHistory;

  @override
  Future<void> loadOlder() async {
    if (_loadingHistory || _older.isEmpty || _disposed) return;
    _loadingHistory = true;
    _emitMessages();
    final done = Completer<void>();
    _schedule(historyLatency, () {
      final start = max(0, _older.length - pageSize);
      _messages.insertAll(0, _older.sublist(start));
      _older.removeRange(start, _older.length);
      _loadingHistory = false;
      _emitMessages();
      done.complete();
    });
    return done.future;
  }

  @override
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final message = ChatMessage(
      id: _newId(),
      text: trimmed,
      isFromMe: true,
      timestamp: DateTime.now(),
      status: MessageStatus.sending,
    );
    _messages.add(message);
    _emitMessages();
    _deliver(message.id);
  }

  @override
  Future<void> resendMessage(String messageId) async {
    final i = _indexOf(messageId);
    if (i < 0 || _messages[i].status != MessageStatus.failed) return;
    _messages[i] = _messages[i].copyWith(status: MessageStatus.sending);
    _emitMessages();
    _deliver(messageId);
  }

  @override
  void markAllRead() {
    if (_unread == 0) return;
    _unread = 0;
    _unreadController.add(_unread);
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    _messagesController.close();
    _unreadController.close();
  }

  /// 600ms 后得到发送结果；成功的话，在发送 1 秒后客服自动回复。
  void _deliver(String id) {
    _schedule(_sendLatency, () {
      final ok = _random.nextDouble() >= failureRate;
      final i = _indexOf(id);
      if (i < 0) return;
      _messages[i] = _messages[i]
          .copyWith(status: ok ? MessageStatus.sent : MessageStatus.failed);
      _emitMessages();
      if (ok) _schedule(_replyDelay - _sendLatency, _autoReply);
    });
  }

  void _autoReply() {
    _messages.add(ChatMessage(
      id: _newId(),
      text: _replies[_replyIndex++ % _replies.length],
      isFromMe: false,
      timestamp: DateTime.now(),
    ));
    _emitMessages();
    _unread++;
    _unreadController.add(_unread);
  }

  void _schedule(Duration delay, void Function() action) {
    late final Timer timer;
    timer = Timer(delay, () {
      _timers.remove(timer);
      if (!_disposed) action();
    });
    _timers.add(timer);
  }

  int _indexOf(String id) => _messages.indexWhere((m) => m.id == id);

  String _newId() => 'm${DateTime.now().microsecondsSinceEpoch}_${_idSeq++}';

  void _emitMessages() => _messagesController.add(List.unmodifiable(_messages));
}

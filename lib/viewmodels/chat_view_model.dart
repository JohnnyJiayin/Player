import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/chat_message.dart';
import '../services/chat_service.dart';

/// 聊天页和主页红点共用的状态。只依赖抽象的 [ChatService]。
class ChatViewModel extends ChangeNotifier {
  ChatViewModel(this._service)
      : _messages = _service.messages,
        _unreadCount = _service.unreadCount {
    _subscriptions.addAll([
      _service.messagesStream.listen(_onMessages),
      _service.unreadCountStream.listen(_onUnread),
    ]);
  }

  final ChatService _service;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  List<ChatMessage> _messages;
  int _unreadCount;
  bool _isViewing = false;

  /// 按时间从旧到新。
  List<ChatMessage> get messages => _messages;

  int get unreadCount => _unreadCount;

  bool get hasUnread => _unreadCount > 0;

  /// 还有更早的消息（滑到顶部时加载）。
  bool get hasMoreHistory => _service.hasMoreHistory;

  /// 正在加载更早的消息（顶部显示加载指示）。
  bool get isLoadingHistory => _service.isLoadingHistory;

  /// 滑到顶部时调用：加载更早的一页。没有更多或正在加载时什么也不做。
  Future<void> loadOlder() async {
    if (!_service.hasMoreHistory || _service.isLoadingHistory) return;
    await _service.loadOlder();
  }

  /// 进入聊天页：清空未读；在页面内收到的新消息直接算已读。
  void enterChat() {
    _isViewing = true;
    _service.markAllRead();
  }

  void leaveChat() {
    _isViewing = false;
  }

  void send(String text) {
    if (text.trim().isEmpty) return;
    _service.sendMessage(text);
  }

  void resend(String messageId) {
    _service.resendMessage(messageId);
  }

  void _onMessages(List<ChatMessage> messages) {
    _messages = messages;
    notifyListeners();
  }

  void _onUnread(int count) {
    if (_isViewing && count > 0) {
      _service.markAllRead();
      return;
    }
    _unreadCount = count;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }
}

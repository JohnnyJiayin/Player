import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/conversation_summary.dart';
import '../services/chat_service.dart';

/// 管理员会话列表（M-01、M-03）。只依赖抽象的 [ChatService]。
class AdminInboxViewModel extends ChangeNotifier {
  AdminInboxViewModel(this._service) : _conversations = _service.conversations {
    _sub = _service.conversationsStream.listen((list) {
      _conversations = list;
      notifyListeners();
    });
  }

  final ChatService _service;
  late final StreamSubscription<List<ConversationSummary>> _sub;
  List<ConversationSummary> _conversations;
  bool _isLoadingMore = false;

  /// 按最新消息时间从新到旧。
  List<ConversationSummary> get conversations => _conversations;

  bool get hasMore => _service.hasMoreConversations;

  bool get isLoadingMore => _isLoadingMore;

  /// 有会话被删除（用户注销了账号）时发出会话 id。
  Stream<String> get deletedConversations => _service.conversationDeletedStream;

  Future<void> refresh() => _service.refreshConversations();

  /// 滑到底部时调用：加载下一页。
  Future<void> loadMore() async {
    if (_isLoadingMore || !_service.hasMoreConversations) return;
    _isLoadingMore = true;
    notifyListeners();
    try {
      await _service.loadMoreConversations();
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  /// 打开一个会话（M-02）。之后聊天页显示的就是这个会话。
  void open(String conversationId) {
    unawaited(_service.openConversation(conversationId));
  }

  /// 离开会话页。
  void close() => _service.closeConversation();

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

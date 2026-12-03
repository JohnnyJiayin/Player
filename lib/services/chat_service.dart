import '../models/chat_message.dart';

/// 客服聊天的抽象。ViewModel 和 View 只能依赖这个类。
abstract class ChatService {
  /// 全部消息，按时间从旧到新。
  List<ChatMessage> get messages;

  int get unreadCount;

  Stream<List<ChatMessage>> get messagesStream;

  Stream<int> get unreadCountStream;

  /// 是否还有更早的历史消息可以加载。
  bool get hasMoreHistory;

  /// 是否正在加载更早的消息。
  bool get isLoadingHistory;

  /// 加载更早的一页消息（插到列表前面），通过 [messagesStream] 通知。
  /// 正在加载或没有更多时什么也不做。
  Future<void> loadOlder();

  /// 发送一条消息。消息先以 [MessageStatus.sending] 出现在列表里，
  /// 之后通过 [messagesStream] 更新为 sent 或 failed。
  Future<void> sendMessage(String text);

  /// 重发一条失败的消息。
  Future<void> resendMessage(String messageId);

  /// 把所有消息标记为已读。
  void markAllRead();

  void dispose();
}

import '../models/chat_message.dart';

/// 客服聊天的抽象。ViewModel 和 View 只能依赖这个类。
abstract class ChatService {
  /// 全部消息，按时间从旧到新。
  List<ChatMessage> get messages;

  int get unreadCount;

  Stream<List<ChatMessage>> get messagesStream;

  Stream<int> get unreadCountStream;

  /// 发送一条消息。消息先以 [MessageStatus.sending] 出现在列表里，
  /// 之后通过 [messagesStream] 更新为 sent 或 failed。
  Future<void> sendMessage(String text);

  /// 重发一条失败的消息。
  Future<void> resendMessage(String messageId);

  /// 把所有消息标记为已读。
  void markAllRead();

  void dispose();
}

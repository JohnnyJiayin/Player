import '../models/chat_message.dart';
import '../models/conversation_summary.dart';

/// 客服聊天的抽象。ViewModel 和 View 只能依赖这个类。
///
/// 普通用户只有一个会话（和客服的），[messages]、[sendMessage] 等都针对它。
///
/// 管理员有一个会话列表（[conversations]，M-01）；用 [openConversation] 打开其中一个之后，
/// [messages]、[sendMessage]、[markAllRead] 等针对打开的这个会话，用法和普通用户一样（M-02）。
abstract class ChatService {
  /// 单个图片 / 文件的大小上限，和后端的 ATTACHMENT_MAX_BYTES 一致（U-05）。
  static const maxAttachmentBytes = 20 * 1024 * 1024;

  /// 当前会话的全部消息，按时间从旧到新。管理员没有打开会话时为空。
  List<ChatMessage> get messages;

  /// 主页红点用的未读数：普通用户是自己会话的未读数，管理员是所有会话未读数之和。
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

  /// 发送图片 / 文件（U-05）。[attachment] 是本机选好的文件（有 [ChatAttachment.localPath]，没有 id）。
  /// 消息先以 [MessageStatus.sending] 出现，上传过程中更新 [ChatMessage.uploadProgress]，
  /// 之后变成 sent 或 failed；失败后用 [resendMessage] 重发（已经传完的不会再传一遍）。
  Future<void> sendAttachment(ChatAttachment attachment);

  /// 重发一条失败的消息（文字、图片、文件都可以）。
  Future<void> resendMessage(String messageId);

  /// 取附件的内容，返回本机文件路径：图片显示、文件打开都用它。
  /// 自己发的直接用本机文件；别人发的下载一次，之后用缓存。失败抛异常。
  Future<String> loadAttachment(ChatAttachment attachment);

  /// 把当前会话的所有消息标记为已读。
  void markAllRead();

  // ---------------------------------------------------------------- 管理员

  /// 管理员的会话列表，按最新消息时间从新到旧；普通用户恒为空。
  List<ConversationSummary> get conversations;

  Stream<List<ConversationSummary>> get conversationsStream;

  /// 会话列表是否还有下一页。
  bool get hasMoreConversations;

  /// 加载会话列表的下一页。
  Future<void> loadMoreConversations();

  /// 重新拉取会话列表（下拉刷新）。
  Future<void> refreshConversations();

  /// 管理员打开一个会话：之后 [messages] 等针对这个会话。
  /// 调用后 [messages] 立刻切换（之前打开过的话先显示上次的内容），再从后端加载。
  Future<void> openConversation(String conversationId);

  /// 管理员离开会话页。
  void closeConversation();

  /// 有会话被删除（用户注销了账号）时发出会话 id。
  Stream<String> get conversationDeletedStream;

  void dispose();
}

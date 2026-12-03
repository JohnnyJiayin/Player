import 'package:flutter/foundation.dart';

/// 消息发送状态（只对自己发的消息有意义）。
enum MessageStatus { sending, sent, failed }

@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.text,
    required this.isFromMe,
    required this.timestamp,
    this.status = MessageStatus.sent,
    this.serverId,
  });

  /// 列表里的唯一标识。连后端时就是 client_msg_id（发送前在本机生成），
  /// 所以发送中 → 已发送、WebSocket 回显都是同一个 id，气泡不会闪。
  final String id;
  final String text;
  final bool isFromMe;
  final DateTime timestamp;
  final MessageStatus status;

  /// 服务端消息 id（递增）；还没发送成功的消息为 null。用于翻页和已读位置。
  final String? serverId;

  ChatMessage copyWith({
    String? text,
    DateTime? timestamp,
    MessageStatus? status,
    String? serverId,
  }) {
    return ChatMessage(
      id: id,
      text: text ?? this.text,
      isFromMe: isFromMe,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      serverId: serverId ?? this.serverId,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatMessage &&
      other.id == id &&
      other.text == text &&
      other.isFromMe == isFromMe &&
      other.timestamp == timestamp &&
      other.status == status &&
      other.serverId == serverId;

  @override
  int get hashCode => Object.hash(id, text, isFromMe, timestamp, status, serverId);
}

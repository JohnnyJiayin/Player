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
  });

  final String id;
  final String text;
  final bool isFromMe;
  final DateTime timestamp;
  final MessageStatus status;

  ChatMessage copyWith({String? text, DateTime? timestamp, MessageStatus? status}) {
    return ChatMessage(
      id: id,
      text: text ?? this.text,
      isFromMe: isFromMe,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatMessage &&
      other.id == id &&
      other.text == text &&
      other.isFromMe == isFromMe &&
      other.timestamp == timestamp &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, text, isFromMe, timestamp, status);
}

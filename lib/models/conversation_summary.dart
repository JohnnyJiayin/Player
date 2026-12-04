import 'package:flutter/foundation.dart';

/// 管理员会话列表里的一行（M-01）：一个用户的会话。
@immutable
class ConversationSummary {
  const ConversationSummary({
    required this.id,
    required this.userName,
    this.phoneMasked,
    this.unreadCount = 0,
    this.lastMessageText,
    this.lastMessageAt,
  });

  final String id;

  /// 用户的显示名。
  final String userName;

  /// 打码的手机号，例如 138****0000；Apple 登录的用户为 null。
  final String? phoneMasked;

  /// 管理员这一侧的未读数（用户发来、管理员还没读的）。
  final int unreadCount;

  /// 最后一条消息的内容和时间。
  final String? lastMessageText;
  final DateTime? lastMessageAt;

  ConversationSummary copyWith({
    int? unreadCount,
    String? lastMessageText,
    DateTime? lastMessageAt,
  }) {
    return ConversationSummary(
      id: id,
      userName: userName,
      phoneMasked: phoneMasked,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessageText: lastMessageText ?? this.lastMessageText,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ConversationSummary &&
      other.id == id &&
      other.userName == userName &&
      other.phoneMasked == phoneMasked &&
      other.unreadCount == unreadCount &&
      other.lastMessageText == lastMessageText &&
      other.lastMessageAt == lastMessageAt;

  @override
  int get hashCode =>
      Object.hash(id, userName, phoneMasked, unreadCount, lastMessageText, lastMessageAt);
}

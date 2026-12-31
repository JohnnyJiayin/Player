import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../models/chat_message.dart';
import '../theme/app_theme.dart';
import 'chat_attachment_view.dart';

/// 一条聊天消息：我发的靠右（金底黑字），对方的靠左（深灰底白字）。
/// 图片消息直接显示图片（不加气泡底色），文件消息是一张文件卡片（U-05）。
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.message,
    this.onRetry,
    this.peerIsUser = false,
    this.loadAttachment,
    this.openFile,
  });

  final ChatMessage message;

  /// 对方是不是用户。普通用户看到的对方是客服（耳机头像）；
  /// 管理员看到的对方是用户（人像头像）。
  final bool peerIsUser;

  /// 发送失败时点击感叹号（或气泡）重发。
  final VoidCallback? onRetry;

  /// 取图片 / 文件内容；不传时附件只显示一行摘要。
  final AttachmentLoader? loadAttachment;

  /// 用系统打开文件。
  final FileOpener? openFile;

  static const _avatarSize = 32.0;
  static const _avatarGap = 8.0;

  @override
  Widget build(BuildContext context) {
    final isMe = message.isFromMe;
    final maxBubbleWidth = MediaQuery.sizeOf(context).width * 0.70;
    final failed = isMe && message.status == MessageStatus.failed;

    final decoration = BoxDecoration(
      color: isMe ? AppColors.gold : AppColors.surface,
      border: isMe ? null : Border.all(color: AppColors.divider),
      borderRadius: BorderRadius.only(
        topLeft: const Radius.circular(18),
        topRight: const Radius.circular(18),
        bottomLeft: Radius.circular(isMe ? 18 : 4),
        bottomRight: Radius.circular(isMe ? 4 : 18),
      ),
    );
    final attachment = message.attachment;
    final load = loadAttachment;
    final open = openFile;

    Widget bubble;
    if (attachment != null && load != null && attachment.isImage) {
      bubble = ChatImageAttachment(
        message: message,
        load: load,
        maxWidth: MediaQuery.sizeOf(context).width * 0.6,
      );
    } else if (attachment != null && load != null && open != null) {
      bubble = Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: decoration,
          child: ChatFileAttachment(
            message: message,
            load: load,
            open: open,
            maxWidth: maxBubbleWidth,
          ),
        ),
      );
    } else {
      bubble = Container(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: decoration,
        child: Text(
          message.preview,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: isMe ? AppColors.onGold : AppColors.textPrimary,
                height: 1.4,
              ),
        ),
      );
    }
    if (failed && onRetry != null) {
      bubble = GestureDetector(onTap: onRetry, child: bubble);
    }

    final row = Row(
      mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!isMe) ...[
          _PeerAvatar(size: _avatarSize, isUser: peerIsUser),
          const SizedBox(width: _avatarGap),
        ],
        if (isMe) ...[_StatusMark(message: message, onRetry: onRetry), const SizedBox(width: 6)],
        Flexible(child: bubble),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          row,
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsets.only(
              left: isMe ? 0 : _avatarSize + _avatarGap,
              right: isMe ? 2 : 0,
            ),
            child: _MetaLine(message: message),
          ),
        ],
      ),
    );
  }
}

class _PeerAvatar extends StatelessWidget {
  const _PeerAvatar({required this.size, required this.isUser});

  final double size;
  final bool isUser;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.surface,
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Icon(
        isUser ? Icons.person_rounded : Icons.support_agent_rounded,
        size: size * 0.56,
        color: AppColors.gold,
      ),
    );
  }
}

/// 气泡左侧的状态标记：发送中转圈，失败显示红色感叹号（可点击重发）。
class _StatusMark extends StatelessWidget {
  const _StatusMark({required this.message, this.onRetry});

  final ChatMessage message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    switch (message.status) {
      case MessageStatus.sending:
        return const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: AppColors.textSecondary,
            ),
          ),
        );
      case MessageStatus.failed:
        return Tooltip(
          message: context.tr('重新发送'),
          child: InkResponse(
            onTap: onRetry,
            radius: 18,
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.error_rounded, color: AppColors.error, size: 20),
            ),
          ),
        );
      case MessageStatus.sent:
        return const SizedBox.shrink();
    }
  }
}

/// 气泡下方的时间（我发的消息再加上发送状态）。
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppColors.textSecondary,
          fontWeight: FontWeight.w400,
        );
    final time = formatMessageTime(context, message.timestamp);
    if (!message.isFromMe) return Text(time, style: style);

    final (String status, Color color) = switch (message.status) {
      MessageStatus.sending => (context.tr('发送中'), AppColors.textSecondary),
      MessageStatus.sent => (context.tr('已发送'), AppColors.textSecondary),
      MessageStatus.failed => (context.tr('发送失败，点击重发'), AppColors.error),
    };
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$time · '),
          TextSpan(text: status, style: TextStyle(color: color)),
        ],
      ),
      style: style,
    );
  }
}

/// 今天：HH:mm；昨天：昨天 HH:mm；更早：M月d日 HH:mm。
String formatMessageTime(BuildContext context, DateTime time, {DateTime? now}) {
  final n = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(time.hour)}:${two(time.minute)}';
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(time.year, time.month, time.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return hm;
  if (diff == 1) return "${context.tr('昨天')} $hm";
  if (Localizations.localeOf(context).languageCode != 'zh') {
    return '${MaterialLocalizations.of(context).formatCompactDate(time)} $hm';
  }
  if (time.year == n.year) return '${time.month}月${time.day}日 $hm';
  return '${time.year}年${time.month}月${time.day}日 $hm';
}

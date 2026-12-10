import 'package:flutter/foundation.dart';

/// 消息发送状态（只对自己发的消息有意义）。
enum MessageStatus { sending, sent, failed }

/// 附件种类：图片在气泡里直接显示；文件显示文件名，点开下载后用系统打开。
enum AttachmentKind { image, file }

/// 聊天里的图片 / 文件（U-05）。
@immutable
class ChatAttachment {
  const ChatAttachment({
    required this.kind,
    required this.filename,
    required this.size,
    this.id,
    this.contentType,
    this.width,
    this.height,
    this.localPath,
  });

  /// 后端的附件 id；自己刚选的、还没上传成功的为 null。
  final String? id;
  final AttachmentKind kind;
  final String filename;

  /// 字节数。
  final int size;
  final String? contentType;

  /// 图片的宽高（像素），用来在图片加载出来之前占好位置；不知道时为 null。
  final int? width;
  final int? height;

  /// 本机上的文件：自己发的就是选的那个文件，不用再下载。
  final String? localPath;

  bool get isImage => kind == AttachmentKind.image;

  ChatAttachment copyWith({String? id, String? localPath}) {
    return ChatAttachment(
      id: id ?? this.id,
      kind: kind,
      filename: filename,
      size: size,
      contentType: contentType,
      width: width,
      height: height,
      localPath: localPath ?? this.localPath,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatAttachment &&
      other.id == id &&
      other.kind == kind &&
      other.filename == filename &&
      other.size == size &&
      other.contentType == contentType &&
      other.width == width &&
      other.height == height &&
      other.localPath == localPath;

  @override
  int get hashCode =>
      Object.hash(id, kind, filename, size, contentType, width, height, localPath);
}

@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.text,
    required this.isFromMe,
    required this.timestamp,
    this.status = MessageStatus.sent,
    this.serverId,
    this.attachment,
    this.uploadProgress = 0,
  });

  /// 列表里的唯一标识。连后端时就是 client_msg_id（发送前在本机生成），
  /// 所以发送中 → 已发送、WebSocket 回显都是同一个 id，气泡不会闪。
  final String id;

  /// 文字内容；图片 / 文件消息为空字符串。
  final String text;
  final bool isFromMe;
  final DateTime timestamp;
  final MessageStatus status;

  /// 服务端消息 id（递增）；还没发送成功的消息为 null。用于翻页和已读位置。
  final String? serverId;

  /// 图片 / 文件消息的附件；文字消息为 null。
  final ChatAttachment? attachment;

  /// 发送中的图片 / 文件已经上传了多少（0–1）。
  final double uploadProgress;

  /// 会话列表、通知里显示的一行摘要。
  String get preview => switch (attachment) {
        null => text,
        final a when a.isImage => '[图片]',
        final a => '[文件] ${a.filename}',
      };

  ChatMessage copyWith({
    String? text,
    DateTime? timestamp,
    MessageStatus? status,
    String? serverId,
    ChatAttachment? attachment,
    double? uploadProgress,
  }) {
    return ChatMessage(
      id: id,
      text: text ?? this.text,
      isFromMe: isFromMe,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      serverId: serverId ?? this.serverId,
      attachment: attachment ?? this.attachment,
      uploadProgress: uploadProgress ?? this.uploadProgress,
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
      other.serverId == serverId &&
      other.attachment == attachment &&
      other.uploadProgress == uploadProgress;

  @override
  int get hashCode => Object.hash(
      id, text, isFromMe, timestamp, status, serverId, attachment, uploadProgress);
}

/// 按文件头判断是不是聊天里能直接显示的图片（和后端一样：JPEG / PNG / GIF / WebP）。
/// 不是的（比如 HEIC）作为文件发送。
bool isDisplayableImage(List<int> head) {
  bool startsWith(List<int> prefix) {
    if (head.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (head[i] != prefix[i]) return false;
    }
    return true;
  }

  if (startsWith(const [0xFF, 0xD8, 0xFF])) return true; // JPEG
  if (startsWith(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return true; // PNG
  if (startsWith(_ascii('GIF87a')) || startsWith(_ascii('GIF89a'))) return true;
  return head.length >= 12 &&
      startsWith(_ascii('RIFF')) &&
      String.fromCharCodes(head.sublist(8, 12)) == 'WEBP';
}

List<int> _ascii(String s) => s.codeUnits;

/// 文件大小：B / KB / MB，一位小数。
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

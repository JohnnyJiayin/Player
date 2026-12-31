import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../models/chat_message.dart';
import '../services/chat_files.dart';
import '../theme/app_theme.dart';
import '../views/image_viewer_page.dart';

/// 取附件内容（本机文件路径）。
typedef AttachmentLoader = Future<String> Function(ChatAttachment attachment);

/// 用系统打开一个本机文件。
typedef FileOpener = Future<void> Function(String path);

/// 气泡里的图片（U-05）：按宽高比占好位置，加载出来之前显示转圈；点开看大图。
/// 发送中盖一层上传进度。
class ChatImageAttachment extends StatefulWidget {
  const ChatImageAttachment({
    super.key,
    required this.message,
    required this.load,
    required this.maxWidth,
  });

  final ChatMessage message;
  final AttachmentLoader load;
  final double maxWidth;

  static const maxHeight = 280.0;
  static const minSide = 80.0;

  @override
  State<ChatImageAttachment> createState() => _ChatImageAttachmentState();
}

class _ChatImageAttachmentState extends State<ChatImageAttachment> {
  Future<String>? _path;

  ChatAttachment get _attachment => widget.message.attachment!;

  @override
  void initState() {
    super.initState();
    _path = widget.load(_attachment);
  }

  @override
  void didUpdateWidget(ChatImageAttachment old) {
    super.didUpdateWidget(old);
    final before = old.message.attachment!;
    // 换了一个附件才重新取；只是上传进度、状态变了不用。
    if (before.id != _attachment.id && before.localPath != _attachment.localPath) {
      _path = widget.load(_attachment);
    }
  }

  void _retry() => setState(() => _path = widget.load(_attachment));

  /// 按宽高比算显示大小：宽不超过 maxWidth，高不超过 maxHeight。
  Size _displaySize() {
    final a = _attachment;
    final w = a.width, h = a.height;
    final ratio = (w != null && h != null && w > 0 && h > 0) ? w / h : 1.0;
    var width = widget.maxWidth;
    var height = width / ratio;
    if (height > ChatImageAttachment.maxHeight) {
      height = ChatImageAttachment.maxHeight;
      width = height * ratio;
    }
    return Size(
      width.clamp(ChatImageAttachment.minSide, widget.maxWidth),
      height.clamp(ChatImageAttachment.minSide, ChatImageAttachment.maxHeight),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = _displaySize();
    final m = widget.message;
    final uploading = m.isFromMe && m.status == MessageStatus.sending && _attachment.id == null;

    return FutureBuilder<String>(
      future: _path,
      builder: (context, snapshot) {
        final Widget content;
        if (snapshot.hasError) {
          content = InkWell(
            onTap: _retry,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.broken_image_outlined, color: AppColors.textSecondary),
                  const SizedBox(height: 4),
                  Text(context.tr('加载失败，点击重试'),
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                ],
              ),
            ),
          );
        } else if (!snapshot.hasData) {
          content = const Center(
            child: SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold),
            ),
          );
        } else {
          final path = snapshot.data!;
          // 发送失败的点了是重发（气泡外层处理），不打开大图。
          final failed = m.status == MessageStatus.failed;
          content = GestureDetector(
            onTap: failed ? null : () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => ImageViewerPage(path: path),
              ),
            ),
            child: Image.file(
              File(path),
              key: const Key('chat.image'),
              fit: BoxFit.cover,
              width: size.width,
              height: size.height,
              cacheWidth: (size.width * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => const Center(
                child: Icon(Icons.broken_image_outlined, color: AppColors.textSecondary),
              ),
            ),
          );
        }

        return Semantics(
          label: context.tr('图片'),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: size.width,
              height: size.height,
              color: AppColors.surface,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  if (uploading) _UploadOverlay(progress: m.uploadProgress),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UploadOverlay extends StatelessWidget {
  const _UploadOverlay({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Text(
          '${(progress * 100).clamp(0, 100).round()}%',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 气泡里的文件（U-05）：图标、文件名、大小；发送中显示上传进度条。
/// 点一下下载（别人发的第一次要下载）并用系统打开。
class ChatFileAttachment extends StatefulWidget {
  const ChatFileAttachment({
    super.key,
    required this.message,
    required this.load,
    required this.open,
    required this.maxWidth,
  });

  final ChatMessage message;
  final AttachmentLoader load;
  final FileOpener open;
  final double maxWidth;

  @override
  State<ChatFileAttachment> createState() => _ChatFileAttachmentState();
}

class _ChatFileAttachmentState extends State<ChatFileAttachment> {
  bool _opening = false;

  Future<void> _openFile() async {
    if (_opening) return;
    setState(() => _opening = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final path = await widget.load(widget.message.attachment!);
      await widget.open(path);
    } on ChatFilesException catch (e) {
      _toast(messenger, e.message);
    } catch (_) {
      _toast(messenger, '文件下载失败，请重试');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  static void _toast(ScaffoldMessengerState messenger, String text) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(messenger.context.tr(text))));
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final a = m.attachment!;
    final isMe = m.isFromMe;
    final uploading = isMe && m.status == MessageStatus.sending && a.id == null;
    final fg = isMe ? AppColors.onGold : AppColors.textPrimary;
    final sub = isMe ? AppColors.onGold.withValues(alpha: 0.7) : AppColors.textSecondary;
    // 发送中点了没用；发送失败的点了是重发（气泡外层处理），不是打开。
    final canOpen = (a.id != null || a.localPath != null) && m.status != MessageStatus.failed;

    return Semantics(
      button: canOpen,
      label: "${context.tr('文件')} ${a.filename}",
      child: InkWell(
        onTap: canOpen && !uploading ? _openFile : null,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: widget.maxWidth.clamp(0, 260).toDouble(),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  SizedBox.square(
                    dimension: 40,
                    child: Center(
                      child: _opening
                          ? SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                            )
                          : Icon(_iconFor(a.filename), size: 34, color: fg),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.filename,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, height: 1.3),
                        ),
                        const SizedBox(height: 2),
                        Text(formatFileSize(a.size), style: TextStyle(color: sub, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              if (uploading) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: m.uploadProgress,
                  minHeight: 3,
                  color: fg,
                  backgroundColor: sub.withValues(alpha: 0.3),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static IconData _iconFor(String filename) {
    final dot = filename.lastIndexOf('.');
    final ext = dot < 0 ? '' : filename.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'pdf' => Icons.picture_as_pdf_outlined,
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'heif' => Icons.image_outlined,
      'mp4' || 'mov' || 'avi' || 'mkv' => Icons.movie_outlined,
      'mp3' || 'wav' || 'flac' || 'aac' || 'm4a' || 'dsf' || 'dff' => Icons.audio_file_outlined,
      'zip' || 'rar' || '7z' || 'tar' || 'gz' => Icons.folder_zip_outlined,
      'txt' || 'log' || 'doc' || 'docx' || 'md' => Icons.description_outlined,
      'xls' || 'xlsx' || 'csv' => Icons.table_chart_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}

import 'dart:io';

import 'package:flutter/material.dart';
import '../l10n/app_language.dart';

/// 聊天里的图片点开后的大图（U-05）：黑底，双指缩放、拖动，点左上角关闭。
class ImageViewerPage extends StatelessWidget {
  const ImageViewerPage({super.key, required this.path});

  /// 本机图片文件。
  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: context.tr('关闭'),
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: Image.file(
            File(path),
            key: const Key('imageViewer.image'),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54),
          ),
        ),
      ),
    );
  }
}

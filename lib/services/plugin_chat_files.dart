import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../models/chat_message.dart';
import 'chat_files.dart';

/// 用 image_picker（相册、拍照）、file_picker（文件）、open_filex（打开文件）实现的 [ChatFiles]。
class PluginChatFiles implements ChatFiles {
  PluginChatFiles({ImagePicker? imagePicker}) : _images = imagePicker ?? ImagePicker();

  final ImagePicker _images;

  /// 图片压缩：长边不超过 2048 像素，JPEG 质量 85。一般手机照片压到几百 KB。
  static const _maxImageSide = 2048.0;
  static const _imageQuality = 85;

  @override
  Future<ChatAttachment?> pickImage({required bool camera}) async {
    final XFile? picked;
    try {
      picked = await _images.pickImage(
        source: camera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: _maxImageSide,
        maxHeight: _maxImageSide,
        imageQuality: _imageQuality,
        requestFullMetadata: false,
      );
    } on PlatformException catch (e) {
      throw ChatFilesException(_permissionMessage(e, camera: camera));
    }
    if (picked == null) return null;

    final file = File(picked.path);
    final size = await file.length();
    final head = await _head(file);
    if (!isDisplayableImage(head)) {
      // 比如 HEIC：聊天里显示不了，当文件发。
      return ChatAttachment(
        kind: AttachmentKind.file,
        filename: picked.name,
        size: size,
        localPath: picked.path,
      );
    }
    final (width, height) = await _dimensions(picked.path);
    return ChatAttachment(
      kind: AttachmentKind.image,
      filename: _imageName(picked.name),
      size: size,
      width: width,
      height: height,
      localPath: picked.path,
    );
  }

  @override
  Future<ChatAttachment?> pickFile() async {
    final PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile();
    } on PlatformException catch (e) {
      throw ChatFilesException(_permissionMessage(e, camera: false));
    }
    if (picked == null) return null;
    final path = picked.path ?? await _copyToTemp(picked);
    final size = picked.lengthSync() ?? await File(path).length();
    return ChatAttachment(
      kind: AttachmentKind.file,
      filename: picked.name,
      size: size,
      localPath: path,
    );
  }

  @override
  Future<void> open(String path) async {
    final result = await OpenFilex.open(path);
    switch (result.type) {
      case ResultType.done:
        return;
      case ResultType.noAppToOpen:
        throw const ChatFilesException('手机上没有能打开这个文件的应用');
      case ResultType.fileNotFound:
        throw const ChatFilesException('文件不存在，请重试');
      case ResultType.permissionDenied:
      case ResultType.error:
        throw const ChatFilesException('打不开这个文件');
    }
  }

  /// 文件不在本机磁盘上（比如云盘里的）：先拷到临时目录。
  Future<String> _copyToTemp(PlatformFile picked) async {
    final dir = Directory(
      '${(await getTemporaryDirectory()).path}/picked/${DateTime.now().microsecondsSinceEpoch}',
    );
    await dir.create(recursive: true);
    final out = File('${dir.path}/${picked.name}');
    final sink = out.openWrite();
    await sink.addStream(picked.readAsByteStream());
    await sink.close();
    return out.path;
  }

  static Future<List<int>> _head(File file) async {
    final bytes = <int>[];
    await for (final chunk in file.openRead(0, 16)) {
      bytes.addAll(chunk);
    }
    return bytes;
  }

  /// 只读文件头里的宽高，不解码整张图。
  static Future<(int?, int?)> _dimensions(String path) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final result = (descriptor.width, descriptor.height);
      descriptor.dispose();
      buffer.dispose();
      return result;
    } catch (_) {
      return (null, null);
    }
  }

  /// image_picker 给的文件名是随机串，换成 IMG_20261207_153000.jpg 这样的。
  static String _imageName(String original) {
    final dot = original.lastIndexOf('.');
    final ext = dot >= 0 ? original.substring(dot).toLowerCase() : '.jpg';
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'IMG_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}$ext';
  }

  static String _permissionMessage(PlatformException e, {required bool camera}) {
    if (e.code.contains('camera_access_denied')) return '没有相机权限，请在系统设置里允许使用相机';
    if (e.code.contains('photo_access_denied')) return '没有相册权限，请在系统设置里允许访问照片';
    if (camera && e.code.contains('no_available_camera')) return '这台设备没有可用的相机';
    return '无法打开${camera ? '相机' : '文件'}，请重试';
  }
}

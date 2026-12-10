import '../models/chat_message.dart';

/// 聊天里和手机文件打交道的部分（U-05）：选图片 / 文件、用系统打开文件。
/// ViewModel 和 View 只依赖这个类，测试里换成假的。
abstract class ChatFiles {
  /// 选一张图片（压缩过）。[camera] 为 true 时拍照，否则从相册选。
  ///
  /// 返回的 [ChatAttachment] 有 [ChatAttachment.localPath]、文件名、大小、宽高；
  /// 用户取消时返回 null。没有权限等错误抛 [ChatFilesException]。
  Future<ChatAttachment?> pickImage({required bool camera});

  /// 选任意一个文件。用户取消时返回 null，出错抛 [ChatFilesException]。
  Future<ChatAttachment?> pickFile();

  /// 用系统里能打开这类文件的应用打开。打不开时抛 [ChatFilesException]。
  Future<void> open(String path);
}

class ChatFilesException implements Exception {
  const ChatFilesException(this.message);

  /// 可以直接显示给用户的中文。
  final String message;

  @override
  String toString() => 'ChatFilesException($message)';
}

import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/chat_files.dart';

/// 不打开系统相册 / 文件选择器：返回预先设好的附件，记录打开过的文件。
class FakeChatFiles implements ChatFiles {
  FakeChatFiles({this.image, this.file});

  ChatAttachment? image;
  ChatAttachment? file;

  /// 设了就在选择 / 打开时抛出。
  ChatFilesException? error;

  final List<bool> pickedImages = []; // true = 拍照
  int pickedFiles = 0;
  final List<String> opened = [];

  @override
  Future<ChatAttachment?> pickImage({required bool camera}) async {
    pickedImages.add(camera);
    if (error != null) throw error!;
    return image;
  }

  @override
  Future<ChatAttachment?> pickFile() async {
    pickedFiles++;
    if (error != null) throw error!;
    return file;
  }

  @override
  Future<void> open(String path) async {
    if (error != null) throw error!;
    opened.add(path);
  }
}

import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Mock 也分页：每次加载一页更早的消息，加载完就没有更多', (tester) async {
    final s = MockChatService(failureRate: 0, olderMessageCount: 20, pageSize: 15);
    final initial = s.messages.length;
    expect(s.hasMoreHistory, isTrue);

    final f = s.loadOlder();
    expect(s.isLoadingHistory, isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    await f;
    expect(s.isLoadingHistory, isFalse);
    expect(s.messages.length, initial + 15);
    expect(s.messages.first.text, startsWith('历史消息 6'));
    expect(s.hasMoreHistory, isTrue);

    final g = s.loadOlder();
    await tester.pump(const Duration(milliseconds: 500));
    await g;
    expect(s.messages.length, initial + 20);
    expect(s.messages.first.text, startsWith('历史消息 1：'));
    expect(s.hasMoreHistory, isFalse);

    // 时间从旧到新。
    for (var i = 1; i < s.messages.length; i++) {
      expect(s.messages[i].timestamp.isBefore(s.messages[i - 1].timestamp), isFalse);
    }
    s.dispose();
  });

  testWidgets('Mock 发图片：模拟上传进度，传完有附件 id，之后已发送；内容就是本机文件', (tester) async {
    final s = MockChatService(failureRate: 0, olderMessageCount: 0);
    const image = ChatAttachment(
      kind: AttachmentKind.image,
      filename: 'IMG_1.jpg',
      size: 1000,
      localPath: '/tmp/IMG_1.jpg',
    );
    await s.sendAttachment(image);
    final id = s.messages.last.id;
    ChatMessage sent() => s.messages.firstWhere((m) => m.id == id);
    expect(sent().status, MessageStatus.sending);
    expect(sent().uploadProgress, 0);

    await tester.pump(const Duration(milliseconds: 500));
    expect(sent().uploadProgress, 0.5);
    expect(sent().attachment!.id, isNull);

    await tester.pump(const Duration(milliseconds: 500));
    expect(sent().uploadProgress, 1);
    expect(sent().attachment!.id, isNotNull);

    await tester.pump(const Duration(milliseconds: 600));
    expect(sent().status, MessageStatus.sent);
    expect(await s.loadAttachment(sent().attachment!), '/tmp/IMG_1.jpg');

    await tester.pump(const Duration(seconds: 1));
    s.dispose();
  });

  test('附件消息的摘要、图片格式判断、文件大小', () {
    ChatMessage withAttachment(AttachmentKind kind) => ChatMessage(
          id: 'm',
          text: '',
          isFromMe: true,
          timestamp: DateTime(2026),
          attachment: ChatAttachment(kind: kind, filename: '说明书.pdf', size: 1),
        );
    expect(withAttachment(AttachmentKind.image).preview, '[图片]');
    expect(withAttachment(AttachmentKind.file).preview, '[文件] 说明书.pdf');

    expect(isDisplayableImage([0xFF, 0xD8, 0xFF, 0xE0]), isTrue);
    expect(isDisplayableImage([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), isTrue);
    expect(isDisplayableImage('GIF89a'.codeUnits), isTrue);
    expect(isDisplayableImage('RIFF\x00\x00\x00\x00WEBP'.codeUnits), isTrue);
    expect(isDisplayableImage('\x00\x00\x00\x18ftypheic'.codeUnits), isFalse, reason: 'HEIC 当文件发');
    expect(isDisplayableImage('%PDF-1.4'.codeUnits), isFalse);
    expect(isDisplayableImage([]), isFalse);

    expect(formatFileSize(512), '512 B');
    expect(formatFileSize(1536), '1.5 KB');
    expect(formatFileSize(20 * 1024 * 1024), '20.0 MB');
  });
}

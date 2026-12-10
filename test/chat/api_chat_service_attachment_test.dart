import 'dart:io';

import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/api/api_chat_service.dart';
import 'package:bt_remote/services/api/api_client.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../auth/api_test_helpers.dart';
import '../auth/fakes.dart';
import 'fake_chat_backend.dart';

/// 图片 / 文件（U-05）。要读写真实文件，所以用真实的异步（test），不用 testWidgets 的假时钟。
void main() {
  late Directory tmp;
  late FakeAuthService auth;
  late FakeChatBackend backend;
  late FakeConnector connector;
  late ApiChatService service;

  /// 等到条件成立（最多 2 秒）。
  Future<void> until(bool Function() condition, [String? reason]) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(condition(), isTrue, reason: reason);
  }

  ChatMessage only() => service.messages.single;

  /// 本机的一张“图片”：PNG 文件头 + [size] 字节。
  ChatAttachment localImage({int size = 200 * 1024}) {
    final file = File('${tmp.path}/pick.png')
      ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(size, 7)]);
    return ChatAttachment(
      kind: AttachmentKind.image,
      filename: 'IMG_1.png',
      size: file.lengthSync(),
      width: 1600,
      height: 1200,
      localPath: file.path,
    );
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('chat-attachment-test-');
    auth = FakeAuthService(user: FakeAuthService.user);
    backend = FakeChatBackend(userId: FakeAuthService.user.id);
    connector = FakeConnector();
    final client = ApiClient(
      baseUrl: Uri.parse('http://api.test'),
      tokenStore: InMemoryTokenStore(session('a1', 'r1')),
      httpClient: MockClient(backend.handle),
    );
    await client.restore();
    service = ApiChatService(
      client,
      auth,
      connect: connector.call,
      cacheDirectory: () async => Directory('${tmp.path}/cache'),
    );
    await until(() => connector.sockets.isNotEmpty);
  });

  tearDown(() {
    service.dispose();
    tmp.deleteSync(recursive: true);
  });

  test('发图片：先上传（带种类、宽高，报进度），再发 attachment_id；回显后仍用本机文件', () async {
    final progress = <double>[];
    final sub = service.messagesStream.listen((list) {
      if (list.isNotEmpty) progress.add(list.last.uploadProgress);
    });
    final image = localImage();

    await service.sendAttachment(image);
    await until(() => only().status == MessageStatus.sent);
    await sub.cancel();

    final upload = backend.uploads.single;
    expect(upload['kind'], 'image');
    expect(upload['filename'], 'IMG_1.png');
    expect(upload['width'], '1600');
    expect(upload['height'], '1200');
    expect(int.parse(upload['length']!), image.size);

    expect(progress.any((p) => p > 0 && p < 1), isTrue, reason: '上传过程中报了进度：$progress');
    expect(progress, contains(1.0), reason: '传完时是 100%');
    final sentBody = bodyOf(backend.requests.lastWhere((r) => r.url.path.endsWith('/messages')));
    expect(sentBody['attachment_id'], 'att-1');
    expect(sentBody.containsKey('text'), isFalse);

    final m = only();
    expect(m.text, '');
    expect(m.attachment!.id, 'att-1');
    expect(m.attachment!.isImage, isTrue);
    expect(m.attachment!.localPath, image.localPath);
    expect(m.preview, '[图片]');

    // WebSocket 回显（后端的附件没有本机路径）：仍然只有一条，本机路径保留，不用下载。
    connector.last.push({'type': 'message.created', 'message': backend.messages.single});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(only().attachment!.localPath, image.localPath);
    expect(await service.loadAttachment(only().attachment!), image.localPath);
    expect(backend.requestsTo('/attachments/att-1'), isEmpty);
  });

  test('上传失败：标成失败；重发时重新上传', () async {
    backend.uploadFails = true;
    await service.sendAttachment(localImage());
    await until(() => only().status == MessageStatus.failed);
    expect(backend.messages, isEmpty);

    backend.uploadFails = false;
    await service.resendMessage(only().id);
    await until(() => only().status == MessageStatus.sent);
    expect(backend.uploads, hasLength(1));
    expect(backend.messages.single['attachment']['id'], 'att-1');
  });

  test('传完了但发送消息失败：重发不再上传，用同一个附件', () async {
    backend.sendFails = true;
    await service.sendAttachment(localImage());
    await until(() => only().status == MessageStatus.failed);
    expect(backend.uploads, hasLength(1));
    expect(only().attachment!.id, 'att-1');

    backend.sendFails = false;
    await service.resendMessage(only().id);
    await until(() => only().status == MessageStatus.sent);
    expect(backend.uploads, hasLength(1), reason: '不重复上传');
    expect(backend.messages, hasLength(1));
  });

  test('要发的文件在本机找不到了：标成失败，不崩', () async {
    await service.sendAttachment(const ChatAttachment(
      kind: AttachmentKind.file,
      filename: 'gone.pdf',
      size: 10,
      localPath: '/no/such/file.pdf',
    ));
    await until(() => only().status == MessageStatus.failed);
    expect(backend.uploads, isEmpty);
  });

  test('别人发的附件：第一次下载到缓存，之后不再请求；同时打开只下载一次', () async {
    final a = backend.addAttachment(kind: 'file', filename: '说明书.pdf', content: [1, 2, 3, 4]);
    final msg = backend.addMessage(fromUser: false, attachment: a);
    connector.last.push({'type': 'message.created', 'message': msg});
    await until(() => service.messages.isNotEmpty);

    final attachment = only().attachment!;
    expect(attachment.isImage, isFalse);
    expect(attachment.filename, '说明书.pdf');
    expect(attachment.localPath, isNull);
    expect(only().preview, '[文件] 说明书.pdf');

    final paths = await Future.wait([
      service.loadAttachment(attachment),
      service.loadAttachment(attachment),
    ]);
    expect(paths[0], paths[1]);
    expect(paths[0], endsWith('/chat_attachments/att-1/说明书.pdf'));
    expect(File(paths[0]).readAsBytesSync(), [1, 2, 3, 4]);
    expect(backend.requestsTo('/attachments/att-1'), hasLength(1));

    expect(await service.loadAttachment(attachment), paths[0]);
    expect(backend.requestsTo('/attachments/att-1'), hasLength(1), reason: '用缓存');
  });

  test('下载失败抛异常，下次可以重试', () async {
    final a = backend.addAttachment();
    final attachment = ChatAttachment(
      id: a['id'] as String,
      kind: AttachmentKind.image,
      filename: 'photo.png',
      size: 3,
    );
    backend.offline = true;
    await expectLater(service.loadAttachment(attachment), throwsA(isA<ApiException>()));
    backend.offline = false;
    expect(File(await service.loadAttachment(attachment)).existsSync(), isTrue);
  });

  test('退出登录：清掉下载缓存', () async {
    final a = backend.addAttachment();
    final path = await service.loadAttachment(ChatAttachment(
      id: a['id'] as String,
      kind: AttachmentKind.image,
      filename: 'photo.png',
      size: 3,
    ));
    expect(File(path).existsSync(), isTrue);

    await auth.logout();
    await until(() => !Directory('${tmp.path}/cache/chat_attachments').existsSync());
  });
}

import 'package:bt_remote/models/chat_message.dart';
import 'package:bt_remote/services/chat_files.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/theme/app_theme.dart';
import 'package:bt_remote/viewmodels/auth_view_model.dart';
import 'package:bt_remote/viewmodels/chat_view_model.dart';
import 'package:bt_remote/views/chat_page.dart';
import 'package:bt_remote/views/image_viewer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'fake_chat_files.dart';

/// U-05：聊天里发图片和文件。
void main() {
  late MockChatService service;
  late ChatViewModel vm;
  late FakeChatFiles files;

  const image = ChatAttachment(
    kind: AttachmentKind.image,
    filename: 'IMG_1.jpg',
    size: 300 * 1024,
    width: 1200,
    height: 1600,
    localPath: '/tmp/IMG_1.jpg',
  );
  const pdf = ChatAttachment(
    kind: AttachmentKind.file,
    filename: '说明书.pdf',
    size: 2 * 1024 * 1024,
    localPath: '/tmp/说明书.pdf',
  );

  Future<void> open(WidgetTester tester) async {
    // 上传慢一点（10 秒，每秒 10%），关弹层的动画期间不会传完。
    service = MockChatService(
      failureRate: 0,
      olderMessageCount: 0,
      uploadDuration: const Duration(seconds: 10),
    );
    vm = ChatViewModel(service);
    files = FakeChatFiles(image: image, file: pdf);
    final auth = MockAuthService(initialUser: MockAuthService.demoUser);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatViewModel>.value(value: vm),
        ChangeNotifierProvider<AuthViewModel>(create: (_) => AuthViewModel(auth)),
        Provider<ChatFiles>.value(value: files),
      ],
      child: MaterialApp(
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.dark, home: const ChatPage()),
    ));
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    service.dispose();
  }

  Future<void> choose(WidgetTester tester, String option) async {
    await tester.tap(find.byTooltip('发送图片或文件'));
    await tester.pumpAndSettle();
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('单个文件不超过 20MB'), findsOneWidget);
    await tester.tap(find.text(option));
    // 不用 pumpAndSettle：上传进度一直在变，它会一直等到传完。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // 弹层收起
  }

  testWidgets('从相册选图：显示图片和上传进度，传完变已发送；点开看大图', (tester) async {
    await open(tester);
    await choose(tester, '相册');
    expect(files.pickedImages, [false]);

    final sending = service.messages.last;
    expect(sending.attachment!.localPath, image.localPath);
    expect(sending.status, MessageStatus.sending);
    expect(find.byKey(const Key('chat.image')), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('50%'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5)); // 传完
    await tester.pump(const Duration(milliseconds: 600)); // 发送
    expect(service.messages.firstWhere((m) => m.id == sending.id).status, MessageStatus.sent);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('已发送'), findsWidgets);

    await tester.tap(find.byKey(const Key('chat.image')));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);

    await tester.pump(const Duration(seconds: 1)); // 客服自动回复
    await close(tester);
  });

  testWidgets('拍照：用相机选图', (tester) async {
    await open(tester);
    await choose(tester, '拍照');
    expect(files.pickedImages, [true]);
    expect(service.messages.last.attachment!.localPath, image.localPath);
    await tester.pump(const Duration(seconds: 12));
    await close(tester);
  });

  testWidgets('发文件：显示文件名和大小、上传进度条；发出去后点一下用系统打开', (tester) async {
    await open(tester);
    await choose(tester, '文件');
    expect(files.pickedFiles, 1);
    expect(find.text('说明书.pdf'), findsOneWidget);
    expect(find.text('2.0 MB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // 上传中点了没用。
    await tester.tap(find.text('说明书.pdf'));
    await tester.pump();
    expect(files.opened, isEmpty);

    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.text('说明书.pdf'));
    await tester.pump();
    expect(files.opened, ['/tmp/说明书.pdf']);

    await tester.pump(const Duration(seconds: 1));
    await close(tester);
  });

  testWidgets('打不开文件：提示原因', (tester) async {
    await open(tester);
    await choose(tester, '文件');
    await tester.pump(const Duration(seconds: 12));
    files.error = const ChatFilesException('手机上没有能打开这个文件的应用');
    await tester.tap(find.text('说明书.pdf'));
    await tester.pump();
    expect(find.text('手机上没有能打开这个文件的应用'), findsOneWidget);
    await close(tester);
  });

  testWidgets('超过 20MB：不发送，提示', (tester) async {
    await open(tester);
    files.file = const ChatAttachment(
      kind: AttachmentKind.file,
      filename: 'big.zip',
      size: 21 * 1024 * 1024,
      localPath: '/tmp/big.zip',
    );
    final before = service.messages.length;
    await choose(tester, '文件');
    expect(service.messages, hasLength(before));
    expect(find.text('文件不能超过 20MB'), findsOneWidget);
    await close(tester);
  });

  testWidgets('取消选择：什么也不发；没有权限：提示', (tester) async {
    await open(tester);
    files.image = null;
    final before = service.messages.length;
    await choose(tester, '相册');
    expect(service.messages, hasLength(before));

    files.error = const ChatFilesException('没有相册权限，请在系统设置里允许访问照片');
    await choose(tester, '相册');
    expect(find.text('没有相册权限，请在系统设置里允许访问照片'), findsOneWidget);
    expect(service.messages, hasLength(before));
    await close(tester);
  });
}

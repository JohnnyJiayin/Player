import 'package:bt_remote/app.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/views/admin_inbox_page.dart';
import 'package:bt_remote/views/chat_page.dart';
import 'package:bt_remote/views/home_page.dart';
import 'package:bt_remote/views/login_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_locale.dart';

import '../connect_device_guide_test.dart' show FakeSystemSettings;
import 'fake_chat_files.dart';

/// 管理员界面（M-01 ~ M-03、L-08），跑在整套 App + Mock 服务上。
Widget _app({MockAuthService? auth}) => BtRemoteApp(
      createDeviceService: MockDeviceService.new,
      createAuthService: () => auth ?? MockAuthService(latency: Duration.zero),
      createChatService: (a) => MockChatService(auth: a, failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    );

Widget _adminApp() => _app(
      auth: MockAuthService(initialUser: MockAuthService.demoAdmin, latency: Duration.zero),
    );

Future<void> _openSupport(WidgetTester tester) async {
  await tester.tap(find.byTooltip('联系客服'));
  await tester.pumpAndSettle();
}

bool _homeBadgeVisible(WidgetTester tester) => tester
    .widget<Badge>(find.descendant(of: find.byTooltip('联系客服'), matching: find.byType(Badge)))
    .isLabelVisible;

/// 会话列表里从上到下的用户名。
List<String> _namesInOrder(WidgetTester tester) {
  const names = ['用户1234', 'Apple 用户', '用户5678'];
  final found = [
    for (final n in names)
      if (find.text(n).evaluate().isNotEmpty) n,
  ]..sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
  return found;
}

void main() {
  setUp(useChineseLocale);

  testWidgets('L-08 管理员登录后进会话列表，普通用户进自己的会话', (tester) async {
    await tester.pumpWidget(_app());
    await _openSupport(tester);
    expect(find.byType(LoginPage), findsOneWidget);

    await tester.enterText(find.byKey(const Key('login.phone')), MockAuthService.adminPhone);
    await tester.enterText(find.byKey(const Key('login.code')), '123456');
    await tester.pump();
    await tester.tap(find.byKey(const Key('login.agree')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login.submit')));
    await tester.pumpAndSettle();

    expect(find.byType(AdminInboxPage), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);

    // 返回主页后再点进来，还是会话列表。
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    await _openSupport(tester);
    expect(find.byType(AdminInboxPage), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('M-01 会话列表按最新消息时间排序，显示用户名、摘要、时间、未读数', (tester) async {
    await tester.pumpWidget(_adminApp());
    await _openSupport(tester);

    expect(_namesInOrder(tester), ['用户1234', 'Apple 用户', '用户5678']);
    expect(find.text('手机上显示已连接，但 App 里是离线'), findsOneWidget);
    expect(find.text('升级之后音量好像变小了'), findsOneWidget);
    expect(find.text('明白了，谢谢'), findsOneWidget);

    Text badge(String id) => tester.widget<Text>(
          find.descendant(of: find.byKey(Key('inbox.unread.$id')), matching: find.byType(Text)),
        );
    expect(badge('c1').data, '2');
    expect(badge('c2').data, '1');
    expect(find.byKey(const Key('inbox.unread.c3')), findsNothing, reason: '没有未读就不显示角标');
  });

  testWidgets('M-02 / M-03 点进会话能看历史并回复；回来后该会话角标清零，主页红点跟着变', (tester) async {
    await tester.pumpWidget(_adminApp());
    expect(_homeBadgeVisible(tester), isTrue, reason: '有 3 条未读');
    await _openSupport(tester);

    await tester.tap(find.text('用户1234'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.widgetWithText(AppBar, '用户1234'), findsOneWidget);
    expect(find.text('你好，播放器连不上蓝牙了'), findsOneWidget);
    expect(find.byTooltip('账号'), findsNothing, reason: '账号菜单在会话列表上，不在每个会话里');
    expect(find.byIcon(Icons.person_rounded), findsWidgets, reason: '对方是用户，头像是人像');
    expect(find.byIcon(Icons.support_agent_rounded), findsNothing, reason: '不是客服的耳机头像');

    await tester.enterText(find.byType(TextField), '请重启一下播放器');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    expect(find.textContaining('发送中'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('已发送'), findsWidgets);
    // 1 秒后用户回了一句；正在看，直接算已读。
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('好的，我试一下。'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(AdminInboxPage), findsOneWidget);
    expect(find.byKey(const Key('inbox.unread.c1')), findsNothing, reason: '打开过就清零');
    expect(find.byKey(const Key('inbox.unread.c2')), findsOneWidget, reason: '别的会话不受影响');
    expect(find.text('好的，我试一下。'), findsOneWidget, reason: '摘要是最后一条消息');

    // 再打开另一个会话：看到的是它自己的消息。
    await tester.tap(find.text('Apple 用户'));
    await tester.pumpAndSettle();
    expect(find.text('请问怎么升级固件？'), findsOneWidget);
    expect(find.text('请重启一下播放器'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('inbox.unread.c2')), findsNothing);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(_homeBadgeVisible(tester), isFalse, reason: '全部读完，主页红点消失');
  });

  testWidgets('只看了一个会话：别的会话还有未读，主页红点还在', (tester) async {
    await tester.pumpWidget(_adminApp());
    await _openSupport(tester);
    await tester.tap(find.text('用户1234'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(_homeBadgeVisible(tester), isTrue);
  });
}

import 'package:bt_remote/app.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/viewmodels/auth_view_model.dart';
import 'package:bt_remote/views/chat_page.dart';
import 'package:bt_remote/views/home_page.dart';
import 'package:bt_remote/views/login_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_locale.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;
import 'chat/fake_chat_files.dart';

Widget _app({MockAuthService? auth}) => BtRemoteApp(
      createDeviceService: MockDeviceService.new,
      createAuthService: () => auth ?? MockAuthService(latency: Duration.zero),
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    );

Future<void> _openChat(WidgetTester tester) async {
  await tester.tap(find.byTooltip('联系客服'));
  await tester.pumpAndSettle();
}

bool _badgeVisible(WidgetTester tester) => tester
    .widget<Badge>(find.descendant(of: find.byTooltip('联系客服'), matching: find.byType(Badge)))
    .isLabelVisible;

Future<void> _fillForm(WidgetTester tester, {String phone = '13800000000', String code = '123456'}) async {
  await tester.enterText(find.byKey(const Key('login.phone')), phone);
  await tester.enterText(find.byKey(const Key('login.code')), code);
  await tester.pump();
}

void main() {
  setUp(useChineseLocale);

  testWidgets('未登录：主页不显示红点，点聊天图标进登录页', (tester) async {
    await tester.pumpWidget(_app());
    expect(_badgeVisible(tester), isFalse, reason: '未登录时不显示红点');

    await _openChat(tester);
    expect(find.byType(LoginPage), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);
  });

  testWidgets('已登录：主页有红点，点聊天图标直接进聊天页', (tester) async {
    await tester.pumpWidget(_app(auth: MockAuthService(initialUser: MockAuthService.demoUser)));
    expect(_badgeVisible(tester), isTrue);
    await _openChat(tester);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
  });

  testWidgets('Mock 登录成功后替换成聊天页，返回直接回主页', (tester) async {
    await tester.pumpWidget(_app());
    await _openChat(tester);
    await _fillForm(tester);
    await tester.tap(find.byKey(const Key('login.agree')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login.submit')));
    await tester.pumpAndSettle();

    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing, reason: 'pushReplacement，登录页不留在栈里');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('没勾选协议就登录：提示先同意协议，停在登录页', (tester) async {
    await tester.pumpWidget(_app());
    await _openChat(tester);
    await _fillForm(tester);
    await tester.tap(find.byKey(const Key('login.submit')));
    await tester.pump();

    expect(find.text(AuthViewModel.agreementRequiredMessage), findsOneWidget);
    expect(find.byType(LoginPage), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('验证码错误：提示错误，停在登录页', (tester) async {
    await tester.pumpWidget(_app());
    await _openChat(tester);
    await _fillForm(tester, code: '000000');
    await tester.tap(find.byKey(const Key('login.agree')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('login.submit')));
    await tester.pump(Duration.zero);
    await tester.pump();

    expect(find.text('验证码不正确'), findsOneWidget);
    expect(find.byType(LoginPage), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('点协议名打开协议页', (tester) async {
    await tester.pumpWidget(_app());
    await _openChat(tester);
    await tester.tapOnText(find.textRange.ofSubstring('《隐私政策》'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '隐私政策'), findsOneWidget);
  });

  testWidgets('手机号不合法时“获取验证码”不可点；获取后倒计时期间也不可点', (tester) async {
    await tester.pumpWidget(_app());
    await _openChat(tester);

    OutlinedButton button() =>
        tester.widget<OutlinedButton>(find.byKey(const Key('login.sendCode')));

    expect(button().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('login.phone')), '1380000');
    await tester.pump();
    expect(button().onPressed, isNull);

    await tester.enterText(find.byKey(const Key('login.phone')), '13800000000');
    await tester.pump();
    expect(button().onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('login.sendCode')));
    await tester.pump(Duration.zero); // Mock 的网络延迟设为 0，也要让定时器跑一下
    await tester.pump();
    expect(find.text('60 秒后重发'), findsOneWidget);
    expect(button().onPressed, isNull);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('59 秒后重发'), findsOneWidget);

    await tester.pump(const Duration(seconds: 59));
    expect(find.text('获取验证码'), findsOneWidget);
    expect(button().onPressed, isNotNull);
  });

  testWidgets('iOS 显示 Apple 登录按钮', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await tester.pumpWidget(_app());
    await _openChat(tester);
    expect(find.byKey(const Key('login.apple')), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android 不显示 Apple 登录按钮', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.pumpWidget(_app());
    await _openChat(tester);
    expect(find.byKey(const Key('login.apple')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}

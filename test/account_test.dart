import 'package:bt_remote/app.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/views/admin_inbox_page.dart';
import 'package:bt_remote/views/chat_page.dart';
import 'package:bt_remote/views/delete_account_page.dart';
import 'package:bt_remote/views/home_page.dart';
import 'package:bt_remote/views/login_page.dart';
import 'package:bt_remote/widgets/account_menu.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_locale.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;
import 'chat/fake_chat_files.dart';

/// 退出登录（L-06）和注销账号（L-07），跑在整套 App + Mock 服务上。
late MockAuthService _auth;

Widget _app({bool admin = false}) {
  _auth = MockAuthService(
    initialUser: admin ? MockAuthService.demoAdmin : MockAuthService.demoUser,
    latency: Duration.zero,
  );
  return BtRemoteApp(
    createDeviceService: MockDeviceService.new,
    createAuthService: () => _auth,
    createChatService: (a) => MockChatService(auth: a, failureRate: 0),
    createSystemSettings: FakeSystemSettings.new,
    createChatFiles: FakeChatFiles.new,
  );
}

Future<void> _openSupport(WidgetTester tester) async {
  await tester.tap(find.byTooltip('联系客服'));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('账号'));
  await tester.pumpAndSettle();
}

bool _homeBadgeVisible(WidgetTester tester) => tester
    .widget<Badge>(find.descendant(of: find.byTooltip('联系客服'), matching: find.byType(Badge)))
    .isLabelVisible;

Future<void> _openDeletePage(WidgetTester tester) async {
  await _openSupport(tester);
  await _openMenu(tester);
  await tester.tap(find.text('注销账号'));
  await tester.pumpAndSettle();
  expect(find.byType(DeleteAccountPage), findsOneWidget);
}

void main() {
  setUp(useChineseLocale);

  testWidgets('L-06 聊天页右上角菜单退出登录：回到控制主页，遥控照常可用', (tester) async {
    await tester.pumpWidget(_app());
    await _openSupport(tester);
    await _openMenu(tester);
    expect(find.textContaining('138****0000'), findsOneWidget, reason: '菜单里显示当前账号');

    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account.confirmLogout')));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isFalse);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(ChatPage), findsNothing);
    expect(find.text(AccountMenuButton.loggedOutMessage), findsOneWidget);
    expect(_homeBadgeVisible(tester), isFalse, reason: '退出后不显示未读红点');

    // 遥控功能不受影响。
    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pumpAndSettle();
    expect(tester.widget<MuteSwitch>(find.byType(MuteSwitch)).value, isTrue);

    // 再点客服要重新登录。
    await _openSupport(tester);
    expect(find.byType(LoginPage), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('L-06 退出登录点了取消：什么都不变', (tester) async {
    await tester.pumpWidget(_app());
    await _openSupport(tester);
    await _openMenu(tester);
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isTrue);
    expect(find.byType(ChatPage), findsOneWidget);
  });

  testWidgets('L-06 管理员在会话列表右上角退出登录；菜单里没有注销账号', (tester) async {
    await tester.pumpWidget(_app(admin: true));
    await _openSupport(tester);
    expect(find.byType(AdminInboxPage), findsOneWidget);
    await _openMenu(tester);
    expect(find.text('注销账号'), findsNothing, reason: '管理员账号由后台创建，不能在 App 里注销');

    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account.confirmLogout')));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isFalse);
    expect(find.byType(HomePage), findsOneWidget);
    expect(_homeBadgeVisible(tester), isFalse);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('L-07 注销确认页说明后果；二次确认后注销，回到控制主页', (tester) async {
    await tester.pumpWidget(_app());
    await _openDeletePage(tester);
    expect(find.textContaining('账号会被永久删除'), findsOneWidget);
    expect(find.textContaining('聊天记录会被永久删除'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsWidgets);

    await tester.tap(find.byKey(const Key('deleteAccount.submit')));
    await tester.pumpAndSettle();
    expect(find.text('确定注销账号？'), findsOneWidget, reason: '还要再确认一次');
    expect(_auth.isSignedIn, isTrue);

    await tester.tap(find.byKey(const Key('deleteAccount.confirm')));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isFalse);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(DeleteAccountPage), findsNothing);
    expect(find.byType(ChatPage), findsNothing);
    expect(find.text(DeleteAccountPage.deletedMessage), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('L-07 二次确认时点取消：不注销，停在确认页', (tester) async {
    await tester.pumpWidget(_app());
    await _openDeletePage(tester);

    await tester.tap(find.byKey(const Key('deleteAccount.submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isTrue);
    expect(find.byType(DeleteAccountPage), findsOneWidget);

    await tester.tap(find.text('暂不注销'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
  });

  testWidgets('L-07 注销失败（网络不通）：提示原因，账号还在，停在确认页', (tester) async {
    await tester.pumpWidget(_app());
    await _openDeletePage(tester);
    _auth.failNextDelete = true;

    await tester.tap(find.byKey(const Key('deleteAccount.submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deleteAccount.confirm')));
    await tester.pumpAndSettle();

    expect(_auth.isSignedIn, isTrue);
    expect(find.byType(DeleteAccountPage), findsOneWidget);
    expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}

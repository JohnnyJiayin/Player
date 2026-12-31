import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/theme/app_theme.dart';
import 'package:bt_remote/viewmodels/auth_view_model.dart';
import 'package:bt_remote/viewmodels/chat_view_model.dart';
import 'package:bt_remote/views/chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('消息一屏放得下时自动加载更早的；滑到顶部继续加载，没有更多后停止', (tester) async {
    final service = MockChatService(failureRate: 0, olderMessageCount: 40, pageSize: 15);
    final vm = ChatViewModel(service);
    final auth = MockAuthService(initialUser: MockAuthService.demoUser);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatViewModel>.value(value: vm),
        // 右上角的账号菜单要用。
        ChangeNotifierProvider<AuthViewModel>(create: (_) => AuthViewModel(auth)),
      ],
      child: MaterialApp(
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.dark, home: const ChatPage()),
    ));
    await tester.pump();

    // 预置 4 条一屏放得下：直接开始加载，顶部显示加载指示。
    expect(service.isLoadingHistory, isTrue);
    await tester.pump();
    expect(find.byKey(const Key('chat.loadingHistory')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.loadingHistory')), findsNothing);
    expect(service.messages, hasLength(19));
    expect(service.isLoadingHistory, isFalse, reason: '一屏放满后就不再自动加载');

    // 往上翻，直到全部加载完。
    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 20 && vm.hasMoreHistory; i++) {
      await tester.fling(list, const Offset(0, 3000), 5000);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }
    expect(vm.hasMoreHistory, isFalse);
    expect(service.messages, hasLength(44));
    await tester.fling(list, const Offset(0, 3000), 5000);
    await tester.pumpAndSettle();
    expect(find.text('历史消息 1：您好，请在设置里检查更新。'), findsOneWidget);

    await tester.fling(list, const Offset(0, 3000), 5000);
    await tester.pump();
    expect(find.byKey(const Key('chat.loadingHistory')), findsNothing);
    expect(service.isLoadingHistory, isFalse);

    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    service.dispose();
  });
}

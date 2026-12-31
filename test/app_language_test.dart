import 'package:bt_remote/app.dart';
import 'package:bt_remote/l10n/app_language.dart';
import 'package:bt_remote/l10n/translations.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat/fake_chat_files.dart';
import 'connect_device_guide_test.dart' show FakeSystemSettings;

void main() {
  test('中文地区、文字优先级与未支持语言', () {
    for (final region in ['HK', 'MO', 'TW']) {
      expect(resolveAppLocale([Locale('zh', region)], appLocales).scriptCode, 'Hant');
    }
    expect(resolveAppLocale(const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans', countryCode: 'HK')], appLocales).scriptCode, 'Hans');
    expect(resolveAppLocale(const [Locale('it'), Locale('ja')], appLocales), const Locale('en'));
    expect(resolveAppLocale(null, appLocales), const Locale('en'));
  });

  test('所有译文具有相同的键和数字占位符', () {
    for (final locale in appLocales) {
      if (locale.scriptCode == 'Hans') continue;
      final messages = translations[locale.toLanguageTag()]!;
      expect(messages.keys.toSet(), translations['en']!.keys.toSet());
      for (final entry in messages.entries) {
        expect(entry.value.trim(), isNotEmpty);
        expect(entry.value.contains('{}'), entry.key.contains('{}'), reason: entry.key);
      }
    }
  });

  testWidgets('320 宽屏幕运行时切换系统语言，首页和登录页跟随更新', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearLocalesTestValue);
    dispatcher.localesTestValue = const [Locale('zh', 'CN')];
    await tester.pumpWidget(BtRemoteApp(
      createDeviceService: MockDeviceService.new,
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    ));
    await tester.pumpAndSettle();
    expect(find.text('已连接'), findsOneWidget);
    for (final locale in [...appLocales, const Locale('it')]) {
      dispatcher.localesTestValue = [locale];
      await tester.pumpAndSettle();
      final messages = translations[locale.languageCode == 'it' ? 'en' : locale.toLanguageTag()];
      expect(find.text(messages?['已连接'] ?? '已连接'), findsOneWidget);
      expect(find.byTooltip(messages?['联系客服'] ?? '联系客服'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Support'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsWidgets);
    for (final locale in appLocales) {
      dispatcher.localesTestValue = [locale];
      await tester.pumpAndSettle();
      expect(find.text(translations[locale.toLanguageTag()]?['登录'] ?? '登录'), findsWidgets);
    }
  });

  testWidgets('小屏设备搜索页显示本地化按钮，保留设备名称', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearLocalesTestValue);
    dispatcher.localesTestValue = const [Locale('de', 'DE')];
    await tester.pumpWidget(BtRemoteApp(
      createDeviceService: () => MockDeviceService(devices: const []),
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    for (final locale in appLocales) {
      dispatcher.localesTestValue = [locale];
      await tester.pumpAndSettle();
      expect(find.text('FORMS'), findsOneWidget);
      expect(find.text(translations[locale.toLanguageTag()]?['重新搜索'] ?? '重新搜索'), findsOneWidget);
    }
  });
}

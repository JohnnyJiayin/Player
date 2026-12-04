import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'services/auth_service.dart';
import 'services/chat_service.dart';
import 'services/device_service.dart';
import 'services/system_settings.dart';
import 'theme/app_theme.dart';
import 'viewmodels/auth_view_model.dart';
import 'viewmodels/chat_view_model.dart';
import 'viewmodels/device_view_model.dart';
import 'views/home_page.dart';

/// App 根组件。Service 由外部传入（main.dart 里传 Mock，以后换成 BLE 实现），
/// 这里往下的 ViewModel 和 View 只认识抽象类。
class BtRemoteApp extends StatelessWidget {
  const BtRemoteApp({
    super.key,
    required this.createDeviceService,
    required this.createAuthService,
    required this.createChatService,
    required this.createSystemSettings,
  });

  final DeviceService Function() createDeviceService;
  final AuthService Function() createAuthService;

  /// 聊天 Service 依赖登录状态（登录后连后端，退出后清空），所以拿到 [AuthService]。
  final ChatService Function(AuthService auth) createChatService;
  final SystemSettings Function() createSystemSettings;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<DeviceService>(
          create: (_) => createDeviceService(),
          dispose: (_, s) => s.dispose(),
        ),
        Provider<AuthService>(
          create: (_) => createAuthService(),
          dispose: (_, s) => s.dispose(),
        ),
        Provider<ChatService>(
          create: (c) => createChatService(c.read<AuthService>()),
          dispose: (_, s) => s.dispose(),
        ),
        Provider<SystemSettings>(create: (_) => createSystemSettings()),
        ChangeNotifierProvider<DeviceViewModel>(
          create: (c) => DeviceViewModel(c.read<DeviceService>()),
        ),
        ChangeNotifierProvider<AuthViewModel>(
          create: (c) => AuthViewModel(c.read<AuthService>()),
        ),
        ChangeNotifierProvider<ChatViewModel>(
          create: (c) => ChatViewModel(c.read<ChatService>()),
        ),
      ],
      child: MaterialApp(
        title: '播放器遥控',
        debugShowCheckedModeBanner: false,
        // 固定深色，不跟随系统。
        theme: AppTheme.dark,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.dark,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const HomePage(),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'ble/simulated_ble_central.dart';
import 'feature_flags.dart';
import 'l10n/app_language.dart';
import 'protocol/ble_log.dart';
import 'services/auth_service.dart';
import 'services/chat_files.dart';
import 'services/chat_service.dart';
import 'services/device_service.dart';
import 'services/system_settings.dart';
import 'theme/app_theme.dart';
import 'viewmodels/admin_inbox_view_model.dart';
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
    required this.createChatFiles,
    this.simulator,
    this.showEq = FeatureFlags.eq,
  });

  /// 主页显示 EQ 页。默认隐藏（硬件还没做好），见 [FeatureFlags.eq]。
  final bool showEq;

  /// 用模拟设备运行时（`DEVICE=sim`）传进来，主页长按标题可以打开模拟器面板。
  final SimulatedBleCentral? simulator;

  final DeviceService Function() createDeviceService;
  final AuthService Function() createAuthService;

  /// 聊天 Service 依赖登录状态（登录后连后端，退出后清空），所以拿到 [AuthService]。
  final ChatService Function(AuthService auth) createChatService;
  final SystemSettings Function() createSystemSettings;

  /// 聊天里选图片 / 文件、打开文件（U-05）。
  final ChatFiles Function() createChatFiles;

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
        Provider<ChatFiles>(create: (_) => createChatFiles()),
        Provider<SimulatedBleCentral?>.value(value: simulator),
        ChangeNotifierProvider<DeviceViewModel>(
          create: (c) => DeviceViewModel(c.read<DeviceService>()),
        ),
        ChangeNotifierProvider<AuthViewModel>(
          create: (c) => AuthViewModel(c.read<AuthService>()),
        ),
        ChangeNotifierProvider<ChatViewModel>(
          create: (c) => ChatViewModel(c.read<ChatService>()),
        ),
        ChangeNotifierProvider<AdminInboxViewModel>(
          create: (c) => AdminInboxViewModel(c.read<ChatService>()),
        ),
      ],
      child: _DeviceLifecycle(
        child: MaterialApp(
          title: 'Audirect',
          debugShowCheckedModeBanner: false,
          // 固定深色，不跟随系统。
          theme: AppTheme.dark,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.dark,
          supportedLocales: appLocales,
          localeListResolutionCallback: resolveAppLocale,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: HomePage(showEq: showEq, bleLog: BleLog.shared),
        ),
      ),
    );
  }
}

/// D-01：App 回到前台时重新找一遍设备（用户可能刚去系统设置里连了蓝牙）；
/// 退到后台时停止查找，不在后台扫描。
class _DeviceLifecycle extends StatefulWidget {
  const _DeviceLifecycle({required this.child});

  final Widget child;

  @override
  State<_DeviceLifecycle> createState() => _DeviceLifecycleState();
}

class _DeviceLifecycleState extends State<_DeviceLifecycle> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    final devices = context.read<DeviceViewModel>();
    _listener = AppLifecycleListener(
      onResume: devices.refresh,
      onPause: devices.suspend,
    );
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

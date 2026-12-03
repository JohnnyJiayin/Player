import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/app_settings_system_settings.dart';
import 'services/mock_chat_service.dart';
import 'services/mock_device_service.dart';
import 'services/shared_prefs_device_history_store.dart';
import 'theme/app_theme.dart';

/// 组合根：唯一知道具体实现（Mock）的地方。
/// 接入真实蓝牙时，把 MockDeviceService 换成 BLE 实现即可。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);

  runApp(
    BtRemoteApp(
      // 启动时从本机历史记录恢复设备（D-06）；设备本身仍是 Mock。
      createDeviceService: () =>
          MockDeviceService(history: SharedPrefsDeviceHistoryStore()),
      createChatService: MockChatService.new,
      createSystemSettings: AppSettingsSystemSettings.new,
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/api/api_auth_service.dart';
import 'services/api/api_chat_service.dart';
import 'services/api/api_client.dart';
import 'services/api/apple_credential_provider.dart';
import 'services/api/token_store.dart';
import 'services/app_settings_system_settings.dart';
import 'services/mock_auth_service.dart';
import 'services/mock_chat_service.dart';
import 'services/mock_device_service.dart';
import 'services/device_name_store.dart';
import 'services/shared_prefs_device_history_store.dart';
import 'theme/app_theme.dart';

/// 后端地址，例如 `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000`。
/// 不传时登录和聊天都用 Mock，App 不连后端也能完整跑起来。
const apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// 组合根：唯一知道具体实现的地方。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);

  final api = apiBaseUrl.isEmpty
      ? null
      : ApiClient(baseUrl: Uri.parse(apiBaseUrl), tokenStore: SecureTokenStore());

  runApp(
    BtRemoteApp(
      // 启动时从本机恢复历史设备（D-06）和本地名称（D-10）；设备本身仍是 Mock。
      createDeviceService: () => MockDeviceService(
        history: SharedPrefsDeviceHistoryStore(),
        names: SharedPrefsDeviceNameStore(),
      ),
      createAuthService: () => api == null
          ? MockAuthService()
          : ApiAuthService(api, SignInWithAppleProvider()),
      createChatService: (auth) =>
          api == null ? MockChatService() : ApiChatService(api, auth),
      createSystemSettings: AppSettingsSystemSettings.new,
    ),
  );
}

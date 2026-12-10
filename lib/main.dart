import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'ble/flutter_blue_plus_central.dart';
import 'ble/simulated_ble_central.dart';
import 'services/api/api_auth_service.dart';
import 'services/api/api_chat_service.dart';
import 'services/api/api_client.dart';
import 'services/api/apple_credential_provider.dart';
import 'services/api/token_store.dart';
import 'services/app_settings_system_settings.dart';
import 'services/ble_device_service.dart';
import 'services/device_name_store.dart';
import 'services/mock_auth_service.dart';
import 'services/mock_chat_service.dart';
import 'services/plugin_chat_files.dart';
import 'services/shared_prefs_device_history_store.dart';
import 'theme/app_theme.dart';

/// 后端地址，例如 `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000`。
/// 不传时登录和聊天都用 Mock，App 不连后端也能完整跑起来
///（任意手机号 + 验证码 123456 登录；手机号 13900000000 登录是管理员）。
const apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// 设备从哪里来：
/// - `ble`（默认）：真实蓝牙，找系统已连接的 FORMS，找不到再后台扫描
/// - `sim`：模拟的手机蓝牙和设备，新固件样机到位前联调用。
///   `flutter run --dart-define=DEVICE=sim`，长按主页标题打开模拟器面板
const deviceSource = String.fromEnvironment('DEVICE', defaultValue: 'ble');

/// 免应答模式（临时）：现在的样机固件收到指令不回应答，联调时打开，
/// `flutter run --dart-define=NO_ACK=true`。打开后不握手、设置指令只发不等应答
///（见 `BleDeviceService.noAck`）。固件加上应答后不再需要；不传就是正常的应答流程。
const noAck = bool.fromEnvironment('NO_ACK');

/// 组合根：唯一知道具体实现的地方。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);

  final api = apiBaseUrl.isEmpty
      ? null
      : ApiClient(baseUrl: Uri.parse(apiBaseUrl), tokenStore: SecureTokenStore());

  // 模拟设备的历史和本地名称单独存，不和真机的混在一起。
  if (noAck) debugPrint('⚠️ 免应答模式（NO_ACK）：不握手，设置指令不等应答。只用于联调，正式版不要打开。');

  final simulator = deviceSource == 'sim' ? SimulatedBleCentral.demo() : null;
  final keyPrefix = simulator == null ? '' : 'sim.';

  runApp(
    BtRemoteApp(
      simulator: simulator,
      // 启动时从本机恢复历史设备（D-06）和本地名称（D-10），然后开始找设备（D-01）。
      createDeviceService: () => BleDeviceService(
        central: simulator ?? FlutterBluePlusCentral(),
        noAck: noAck,
        history: SharedPrefsDeviceHistoryStore(
          key: '$keyPrefix${SharedPrefsDeviceHistoryStore.storageKey}',
        ),
        names: SharedPrefsDeviceNameStore(
          key: '$keyPrefix${SharedPrefsDeviceNameStore.storageKey}',
        ),
      ),
      createAuthService: () => api == null
          ? MockAuthService()
          : ApiAuthService(api, SignInWithAppleProvider()),
      createChatService: (auth) =>
          api == null ? MockChatService(auth: auth) : ApiChatService(api, auth),
      createSystemSettings: AppSettingsSystemSettings.new,
      createChatFiles: PluginChatFiles.new,
    ),
  );
}

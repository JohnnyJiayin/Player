import 'package:app_settings/app_settings.dart';
import 'package:flutter/foundation.dart';

import 'system_settings.dart';

/// 基于 app_settings 的实现。
class AppSettingsSystemSettings implements SystemSettings {
  @override
  Future<void> openBluetoothSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AppSettings.openAppSettings(type: AppSettingsType.bluetooth);
    }
    return AppSettings.openAppSettings();
  }

  @override
  Future<void> openAppSettings() => AppSettings.openAppSettings();
}

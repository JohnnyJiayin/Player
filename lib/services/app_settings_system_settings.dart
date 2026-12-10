import 'package:app_settings/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'system_settings.dart';

/// 基于 app_settings（系统设置）和 url_launcher（网页）的实现。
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

  @override
  Future<bool> openUrl(Uri url) async {
    try {
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('打开 $url 失败：$e');
      return false;
    }
  }
}

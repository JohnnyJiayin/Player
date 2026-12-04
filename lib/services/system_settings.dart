/// 打开系统设置页。View 只依赖这个抽象类。
abstract class SystemSettings {
  /// Android 打开系统蓝牙设置；iOS 不能直接跳蓝牙设置（私有 URL 会被拒审），打开本 App 的设置页。
  Future<void> openBluetoothSettings();

  /// 打开本 App 在系统里的设置页（用户在这里给蓝牙权限）。
  Future<void> openAppSettings();
}

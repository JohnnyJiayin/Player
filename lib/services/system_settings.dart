/// 打开系统设置页和外部网页。View 只依赖这个抽象类。
abstract class SystemSettings {
  /// Android 打开系统蓝牙设置；iOS 不能直接跳蓝牙设置（私有 URL 会被拒审），打开本 App 的设置页。
  Future<void> openBluetoothSettings();

  /// 打开本 App 在系统里的设置页（用户在这里给蓝牙权限）。
  Future<void> openAppSettings();

  /// 用系统浏览器打开网页。打不开（比如手机上没有浏览器）返回 false。
  Future<bool> openUrl(Uri url);
}

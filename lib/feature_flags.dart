/// 还没对外开放的功能开关。
abstract final class FeatureFlags {
  /// EQ（协议 5.9 SET_EQ）。硬件 DSP 还在开发，界面先隐藏：主页不显示 EQ 页、不能往上滑。
  /// 协议、Service、ViewModel 都已按协议实现，联调时
  /// `flutter run --dart-define=EQ=true` 打开；硬件好了把默认值改成 true。
  static const eq = bool.fromEnvironment('EQ');

  /// BLE 日志（联调用）：记录收发的原始字节、丢掉的帧和原因，主页标题栏多一个“BLE 日志”按钮，
  /// 点开在屏幕上看。`--dart-define=BLE_LOG=true` 打开，默认关。同时打印到控制台（`adb logcat | grep BLE`）。
  static const bleLog = bool.fromEnvironment('BLE_LOG');
}

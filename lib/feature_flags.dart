/// 还没对外开放的功能开关。
abstract final class FeatureFlags {
  /// EQ（协议 5.9 SET_EQ）。硬件 DSP 还在开发，界面先隐藏：主页不显示 EQ 页、不能往上滑。
  /// 协议、Service、ViewModel 都已按协议实现，联调时
  /// `flutter run --dart-define=EQ=true` 打开；硬件好了把默认值改成 true。
  static const eq = bool.fromEnvironment('EQ');
}

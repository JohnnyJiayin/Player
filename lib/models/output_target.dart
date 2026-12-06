/// 音频从哪一路输出：USB 或蓝牙。
///
/// App 用 SET_OUTPUT（0x13）切换；设备当前的值在 GET_STATE / NOTIFY_STATE 的第 4 个字节。
/// 和增益、音量、静音互相独立，两种输出方式下其他功能完全一样。
enum OutputTarget {
  usb('USB'),
  bluetooth('蓝牙');

  const OutputTarget(this.label);

  /// 界面上显示的标签。
  final String label;
}

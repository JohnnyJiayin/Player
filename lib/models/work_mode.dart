/// 工作模式：USB 或蓝牙（协议 v0.4 第 5 节 work_mode：`00` = USB，`01` = 蓝牙）。
///
/// App 用 SET_WORK_MODE（`13`）切换；设备当前的值在 GET_STATE / NOTIFY_STATE 里（PRD C-08）。
/// 和协议编码的对应关系见 `WorkModeCodec`，不依赖这里的声明顺序。
enum WorkMode {
  usb('USB'),
  bluetooth('蓝牙');

  const WorkMode(this.label);

  /// 界面上显示的标签。
  final String label;
}

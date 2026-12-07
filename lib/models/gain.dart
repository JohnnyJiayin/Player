/// 增益档位 L / M / H（协议 v0.4 第 5 节 gain：`00` / `01` / `02`）。
///
/// LO 不是增益档位，是独立的 lo_mode 字段（见 `DeviceState.isLineOut`）。
/// 和协议编码的对应关系见 `GainCodec`，不依赖这里的声明顺序。
enum Gain {
  low('L'),
  mid('M'),
  high('H');

  const Gain(this.label);

  /// 界面上显示的标签。
  final String label;
}

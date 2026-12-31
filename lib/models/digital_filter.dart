/// DAC（AK4493S）的 PCM 数字滤波器，6 种（协议第 5 节 FILTER 参数 `00`–`05`）。
///
/// App 用 SET_FILTER（`16`）切换；设备当前的值在 GET_STATE / NOTIFY_STATE 里。
/// DSD 的滤波器不设置（硬件方 2026-12-17）。
/// 声明顺序就是界面上的 1–6 档（见 `FilterSelector`）；
/// 和协议编码的对应关系见 `FilterCodec`，不依赖声明顺序。
enum DigitalFilter {
  sharpRollOff('Sharp Roll-off filter'),
  slowRollOff('Slow Roll-off filter'),

  /// 芯片上电默认的滤波器（AK4493S 手册 Table 25）。
  shortDelaySharpRollOff('Short Delay Sharp Roll-off filter'),
  shortDelaySlowRollOff('Short Delay Slow Roll-off filter'),
  superSlowRollOff('Super Slow Roll-off filter'),
  lowDispersionShortDelay('Low Dispersion Short Delay filter');

  const DigitalFilter(this.label);

  /// 芯片手册里的名称，滤波器面板里每档就显示这个。
  final String label;
}

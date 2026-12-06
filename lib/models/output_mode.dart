import 'gain.dart';

/// 增益旋钮的四档：L / M / H / LO（PRD C-02）。旋钮上从左到右就是这个顺序。
///
/// 只是界面上的概念。协议 v0.4 里增益（gain：L/M/H）和 LO 模式（lo_mode）是两个字段：
/// LO 模式下旋钮停在 LO 档，否则停在 gain 对应的档位（[OutputMode.of]）。
/// 转动旋钮时 Service 按 C-02 的规则发 SET_LO_MODE / SET_GAIN。
enum OutputMode {
  low('L'),
  mid('M'),
  high('H'),
  lineOut('LO');

  const OutputMode(this.label);

  /// 界面上显示的标签。
  final String label;

  /// 是增益档位 L / M / H 之一（不是 LO）。
  bool get isGain => this != lineOut;

  /// 对应的增益档位；LO 档为 null。
  Gain? get gain => switch (this) {
        low => Gain.low,
        mid => Gain.mid,
        high => Gain.high,
        lineOut => null,
      };

  /// 设备状态对应的旋钮档位：LO 模式下是 LO，否则是 [gain] 对应的档位。
  static OutputMode of(Gain gain, {required bool isLineOut}) {
    if (isLineOut) return lineOut;
    return switch (gain) {
      Gain.low => low,
      Gain.mid => mid,
      Gain.high => high,
    };
  }
}

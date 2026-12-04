/// 界面音量 0–100 和硬件音量级数 0–16（协议 v0.2）的换算，由 Service 负责。
///
/// - 每 6 个界面刻度是一级：0–5 → 0 级，6–11 → 1 级 … 90–95 → 15 级，96 → 16 级。
/// - 97–100 用户照常可以调、界面照常显示，但下发的还是 16 级，声音和 96 一样。
/// - 设备回传的级数和界面当前值同一级时，界面保持用户调的值（例如 50 不会被改成 48）；
///   级数变了（设备按键调了音量）时，界面显示 级数 × 6。
abstract final class VolumeScale {
  /// 界面音量最大值。
  static const uiMax = 100;

  /// 硬件音量最大级数。
  static const maxLevel = 16;

  /// 每一级对应的界面刻度数。
  static const unitsPerLevel = 6;

  /// 声音还会变化的最大界面音量：96。再往上声音不变。
  static const effectiveMax = maxLevel * unitsPerLevel;

  /// 界面音量 → 下发给设备的级数。
  static int toLevel(int uiVolume) =>
      uiVolume.clamp(0, effectiveMax) ~/ unitsPerLevel;

  /// 设备回传的级数 → 界面音量。[current] 是界面当前的音量，和 [level] 同一级时原样保留。
  static int toUi(int level, {int? current}) {
    final l = level.clamp(0, maxLevel);
    if (current != null && toLevel(current) == l) return current.clamp(0, uiMax);
    return l * unitsPerLevel;
  }
}

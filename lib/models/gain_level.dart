/// 增益档位，按旋钮上从左到右的顺序排列。
enum GainLevel {
  low('L'),
  mid('M'),
  high('H'),
  lo('LO');

  const GainLevel(this.label);

  /// 旋钮上显示的档位标签。
  final String label;
}

/// 输出模式：增益 L / M / H，或 LO 输出（协议 v0.2 第 5 节）。
///
/// 四者互斥，同一时间只能是其中一个。旋钮上四档从左到右就是这个顺序，LO 和 L/M/H 之间隔开（PRD C-02）。
/// 和协议编码 00–03 的对应关系见 `OutputModeCodec`，不依赖这里的声明顺序。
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
}

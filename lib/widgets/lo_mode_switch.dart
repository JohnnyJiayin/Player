import 'package:flutter/material.dart';

import 'segmented_toggle.dart';

/// 增益旋钮下方的“G | LO”开关（PRD C-02）。G 是增益模式，旋钮可以调 L / M / H；
/// LO 时旋钮置灰不能转。[value] 为 true 表示 LO。
class LoModeSwitch extends StatelessWidget {
  const LoModeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  static const _segments = [
    ToggleSegment(value: false, label: 'G', semanticLabel: '增益模式'),
    ToggleSegment(value: true, label: 'LO', semanticLabel: 'LO 模式'),
  ];

  @override
  Widget build(BuildContext context) => SegmentedToggle<bool>(
        segments: _segments,
        value: value,
        onChanged: onChanged,
        enabled: enabled,
      );
}

import 'package:flutter/material.dart';

import 'segmented_toggle.dart';

/// 增益旋钮下方的 LO 开关（PRD C-02），两段：“LO”和带斜杠的“LO”，样子和静音开关一样。
/// 带斜杠的 LO = 不是 LO，旋钮可以调 L / M / H；LO = LO 模式，旋钮置灰不能转。
/// [value] 为 true 表示 LO。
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
    ToggleSegment(value: true, label: 'LO', semanticLabel: 'LO 模式'),
    ToggleSegment(value: false, label: 'LO', slashed: true, semanticLabel: '关闭 LO'),
  ];

  @override
  Widget build(BuildContext context) => SegmentedToggle<bool>(
        segments: _segments,
        value: value,
        onChanged: onChanged,
        enabled: enabled,
      );
}

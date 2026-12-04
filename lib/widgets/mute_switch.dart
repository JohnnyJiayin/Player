import 'package:flutter/material.dart';

import 'segmented_toggle.dart';

/// 静音切换：两个图标组成的分段按钮——喇叭（有声）/ 带斜线的喇叭（静音）。
/// 当前状态的那一段用香槟金高亮。禁用（离线）时的置灰由外层统一处理。
class MuteSwitch extends StatelessWidget {
  const MuteSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  /// true 表示静音。
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SegmentedToggle(
      value: value,
      onChanged: onChanged,
      enabled: enabled,
      off: const ToggleSegment.icon(Icons.volume_up_rounded, semanticLabel: '有声'),
      on: const ToggleSegment.icon(Icons.volume_off_rounded, semanticLabel: '静音'),
    );
  }
}

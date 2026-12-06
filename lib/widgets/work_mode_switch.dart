import 'package:flutter/material.dart';

import '../models/work_mode.dart';
import 'segmented_toggle.dart';

/// 工作模式切换（PRD C-08）：“蓝牙 | USB”两段，蓝牙在左。
class WorkModeSwitch extends StatelessWidget {
  const WorkModeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final WorkMode value;
  final ValueChanged<WorkMode> onChanged;
  final bool enabled;

  static const _segments = [
    ToggleSegment(
      value: WorkMode.bluetooth,
      label: '蓝牙',
      icon: Icons.bluetooth_rounded,
      semanticLabel: '蓝牙模式',
    ),
    ToggleSegment(
      value: WorkMode.usb,
      label: 'USB',
      icon: Icons.usb_rounded,
      semanticLabel: 'USB模式',
    ),
  ];

  @override
  Widget build(BuildContext context) => SegmentedToggle<WorkMode>(
        segments: _segments,
        value: value,
        onChanged: onChanged,
        enabled: enabled,
      );
}

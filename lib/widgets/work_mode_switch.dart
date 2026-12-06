import 'package:flutter/material.dart';

import '../models/work_mode.dart';
import '../theme/app_theme.dart';

/// 工作模式切换（PRD C-08）：“蓝牙 | USB”两段的分段按钮，当前那一段用香槟金高亮。
/// 外观和 [MuteSwitch] 一致。禁用（离线）时的置灰由外层统一处理。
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

  /// 从左到右的顺序：蓝牙在前（PRD C-08）。
  static const order = [WorkMode.bluetooth, WorkMode.usb];

  static IconData _iconOf(WorkMode m) => switch (m) {
    WorkMode.usb => Icons.usb_rounded,
    WorkMode.bluetooth => Icons.bluetooth_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in order) ...[
            if (t != order.first) const SizedBox(width: 2),
            _Segment(
              icon: _iconOf(t),
              label: t.label,
              selected: t == value,
              onTap: enabled && t != value ? () => onChanged(t) : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(19));
    final color = selected ? AppColors.gold : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label模式',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: selected
                  ? AppColors.gold.withValues(alpha: 0.14)
                  : Colors.transparent,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: color,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

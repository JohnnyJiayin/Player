import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 横向电池图标 + 百分比。[active] 为 false（设备离线）时置灰。
class BatteryIndicator extends StatelessWidget {
  const BatteryIndicator({
    super.key,
    required this.level,
    this.active = true,
    this.compact = false,
  });

  final int level;
  final bool active;
  final bool compact;

  static IconData iconFor(int level) {
    if (level >= 95) return Icons.battery_full;
    if (level >= 80) return Icons.battery_6_bar;
    if (level >= 65) return Icons.battery_5_bar;
    if (level >= 50) return Icons.battery_4_bar;
    if (level >= 35) return Icons.battery_3_bar;
    if (level >= 20) return Icons.battery_2_bar;
    if (level >= 8) return Icons.battery_1_bar;
    return Icons.battery_0_bar;
  }

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.gold : AppColors.disabled;
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: active ? AppColors.textPrimary : AppColors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return Semantics(
      label: '电量 $level%',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotatedBox(
            quarterTurns: 1,
            child: Icon(iconFor(level), color: color, size: compact ? 18 : 22),
          ),
          const SizedBox(width: 4),
          Text('$level%', style: textStyle),
        ],
      ),
    );
  }
}

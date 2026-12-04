import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 分段开关的一段：一个图标。
@immutable
class ToggleSegment {
  const ToggleSegment.icon(this.icon, {required this.semanticLabel});

  final IconData icon;
  final String semanticLabel;
}

/// 两段式开关：左边一段是“关”，右边一段是“开”，当前状态的那一段用香槟金高亮。
/// 目前用于静音开关。禁用（离线）时的置灰由外层统一处理。
class SegmentedToggle extends StatelessWidget {
  const SegmentedToggle({
    super.key,
    required this.value,
    required this.onChanged,
    required this.off,
    required this.on,
    this.enabled = true,
  });

  /// true 表示选中右边的 [on]。
  final bool value;
  final ValueChanged<bool> onChanged;
  final ToggleSegment off;
  final ToggleSegment on;
  final bool enabled;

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
          _Segment(
            segment: off,
            selected: !value,
            onTap: enabled && value ? () => onChanged(false) : null,
          ),
          const SizedBox(width: 2),
          _Segment(
            segment: on,
            selected: value,
            onTap: enabled && !value ? () => onChanged(true) : null,
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.segment,
    required this.selected,
    required this.onTap,
  });

  final ToggleSegment segment;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(19));
    final color = selected ? AppColors.gold : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: segment.semanticLabel,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 52,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: radius,
              color: selected
                  ? AppColors.gold.withValues(alpha: 0.14)
                  : Colors.transparent,
            ),
            child: Icon(segment.icon, size: 20, color: color),
          ),
        ),
      ),
    );
  }
}

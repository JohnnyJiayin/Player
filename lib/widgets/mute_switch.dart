import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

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
            icon: Icons.volume_up_rounded,
            semanticLabel: context.tr('有声'),
            selected: !value,
            onTap: enabled && value ? () => onChanged(false) : null,
          ),
          const SizedBox(width: 2),
          _Segment(
            icon: Icons.volume_off_rounded,
            semanticLabel: context.tr('静音'),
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
    required this.icon,
    required this.semanticLabel,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(19));
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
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
            child: Icon(
              icon,
              size: 20,
              color: selected ? AppColors.gold : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

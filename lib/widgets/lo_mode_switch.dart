import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

/// 增益旋钮下方的 LO 按钮（PRD C-02）：一个写着“LO”的圆形按钮，按一下开、再按一下关。
/// 开（LO 模式）时香槟金高亮带光晕，旋钮置灰不能转；关时按钮是暗的，旋钮可以调 L / M / H。
/// [value] 为 true 表示 LO 模式。禁用（离线）时的置灰由外层统一处理。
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

  static const double size = 56;

  @override
  Widget build(BuildContext context) {
    final color = value ? AppColors.gold : AppColors.textSecondary;
    return Semantics(
      button: true,
      toggled: value,
      label: context.tr('LO 模式'),
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: enabled ? () => onChanged(!value) : null,
          customBorder: const CircleBorder(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: value
                  ? Color.alphaBlend(AppColors.gold.withValues(alpha: 0.16), AppColors.surface)
                  : AppColors.surface,
              border: Border.all(
                color: value ? AppColors.gold : AppColors.divider,
                width: value ? 1.6 : 1,
              ),
              boxShadow: [
                if (value)
                  BoxShadow(
                    color: AppColors.gold.withValues(alpha: 0.45),
                    blurRadius: 14,
                    spreadRadius: 1,
                  ),
              ],
            ),
            child: Text(
              'LO',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: color,
                    fontWeight: value ? FontWeight.w700 : FontWeight.w500,
                    letterSpacing: 1,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

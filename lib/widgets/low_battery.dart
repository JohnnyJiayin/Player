import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

/// 主页顶部的低电量横幅（PRD D-03）：“设备电量低，请及时充电”，可以关掉。
/// 什么时候显示由 `DeviceViewModel.showLowBatteryBanner` 决定（同一次连接只弹一次）。
class LowBatteryBanner extends StatelessWidget {
  const LowBatteryBanner({super.key, required this.message, required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.error.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            const Icon(Icons.battery_alert_rounded, size: 18, color: AppColors.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.tr(message),
                style: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
              ),
            ),
            IconButton(
              tooltip: context.tr('关闭'),
              icon: const Icon(Icons.close_rounded, size: 18),
              color: AppColors.textSecondary,
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

/// 设备卡片上的低电量图标（PRD D-03）。设备恢复正常后不显示。
class LowBatteryIcon extends StatelessWidget {
  const LowBatteryIcon({super.key});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: context.tr('电量低'),
      child: Icon(
        Icons.battery_alert_rounded,
        size: 20,
        color: AppColors.error,
        semanticLabel: context.tr('电量低'),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../models/device.dart';
import '../theme/app_theme.dart';
import 'device_problem_notice.dart';
import 'low_battery.dart';
import 'status_dot.dart';

/// 当前设备卡片。离线时仍显示最近使用的设备。
class DeviceCard extends StatelessWidget {
  const DeviceCard({super.key, required this.device, this.isLowBattery = false});

  final Device? device;

  /// 设备报了低电量：名称后面显示低电量图标（D-03）。
  final bool isLowBattery;

  @override
  Widget build(BuildContext context) {
    final d = device;
    final textTheme = Theme.of(context).textTheme;
    final online = d?.isOnline ?? false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 18, 14),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.background,
                border: Border.all(
                  color: online
                      ? AppColors.gold.withValues(alpha: 0.35)
                      : AppColors.divider,
                ),
              ),
              child: Icon(
                Icons.speaker_rounded,
                size: 22,
                color: online ? AppColors.gold : AppColors.disabled,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                d?.name ?? context.tr('未选择设备'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: online
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
            ),
            if (isLowBattery) ...[
              const SizedBox(width: 8),
              const LowBatteryIcon(),
            ],
            const SizedBox(width: 12),
            ConnectionStatus(
              isOnline: online,
              warning: d?.problem == null ? null : DeviceProblemNotice.titleOf(d!.problem!),
            ),
          ],
        ),
      ),
    );
  }
}

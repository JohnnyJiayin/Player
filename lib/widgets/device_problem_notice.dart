import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../models/device.dart';
import '../theme/app_theme.dart';

/// 设备在线但不能控制时，主页控制区换成这块提示。
///
/// 现在只有一种：设备的协议版本比 App 新，提示更新 App。
/// 固件不支持 App 控制的设备握手失败直接断开，不提示升级固件（2026-12-10 硬件方）。
class DeviceProblemNotice extends StatelessWidget {
  const DeviceProblemNotice({super.key, required this.problem});

  final DeviceProblem problem;

  static const appTitle = '需要更新 App';

  static String titleOf(DeviceProblem problem) => switch (problem) {
        DeviceProblem.appUpdateRequired => appTitle,
      };

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.surface,
                border: Border.all(color: AppColors.divider),
              ),
              child: const Icon(Icons.update_rounded, size: 40, color: AppColors.gold),
            ),
            const SizedBox(height: 24),
            Text(
              context.tr(titleOf(problem)),
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('这台播放器的固件比 App 新。请把 App 更新到最新版本后再试。'),
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

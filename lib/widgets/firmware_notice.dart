import 'package:flutter/material.dart';

import '../models/device.dart';
import '../theme/app_theme.dart';
import '../views/firmware_update_guide_page.dart';
import '../views/support_entry.dart';

/// 设备在线但不能控制时，主页控制区换成这块提示（PRD D-08）。
///
/// - 需要升级固件：附 USB 升级教程和“联系客服”入口
/// - 设备的协议版本比 App 新：提示更新 App
class DeviceProblemNotice extends StatelessWidget {
  const DeviceProblemNotice({super.key, required this.problem});

  final DeviceProblem problem;

  static const firmwareTitle = '需要升级固件';
  static const appTitle = '需要更新 App';

  static String titleOf(DeviceProblem problem) => switch (problem) {
        DeviceProblem.firmwareUpdateRequired => firmwareTitle,
        DeviceProblem.appUpdateRequired => appTitle,
      };

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final firmware = problem == DeviceProblem.firmwareUpdateRequired;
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
              child: Icon(
                firmware ? Icons.system_update_alt_rounded : Icons.update_rounded,
                size: 40,
                color: AppColors.gold,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              titleOf(problem),
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              firmware
                  ? '这台播放器已经连上，但固件还不支持用 App 控制。请用 USB 升级固件后再试。'
                  : '这台播放器的固件比 App 新。请把 App 更新到最新版本后再试。',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
            ),
            if (firmware) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const FirmwareUpdateGuidePage()),
                ),
                icon: const Icon(Icons.usb_rounded),
                label: const Text('USB 升级教程'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => openSupport(context),
                icon: const Icon(Icons.chat_bubble_outline_rounded),
                label: const Text('联系客服'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

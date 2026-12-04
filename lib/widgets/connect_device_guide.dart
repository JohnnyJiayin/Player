import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/system_settings.dart';
import '../theme/app_theme.dart';

/// D-07 的提示文字。
const connectDeviceHint = '请在系统蓝牙设置中连接设备';

void _openSettings(BuildContext context) {
  context.read<SystemSettings>().openBluetoothSettings();
}

/// 有历史设备但都不在线时，显示在设备卡片上方、设备列表顶部的提示条。
class ConnectDeviceBanner extends StatelessWidget {
  const ConnectDeviceBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.bluetooth_disabled_rounded, size: 18, color: AppColors.gold),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              connectDeviceHint,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
            ),
          ),
          TextButton(
            onPressed: () => _openSettings(context),
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }
}

/// 一台设备都没有时，替换主页控制区的空状态。
class NoDeviceEmptyState extends StatelessWidget {
  const NoDeviceEmptyState({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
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
              child: const Icon(Icons.bluetooth_searching_rounded,
                  size: 40, color: AppColors.gold),
            ),
            const SizedBox(height: 24),
            Text(
              connectDeviceHint,
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              '连接后回到这里即可控制播放器',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () => _openSettings(context),
              icon: const Icon(Icons.settings_bluetooth_rounded),
              label: const Text('去设置'),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_service.dart';
import '../services/system_settings.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';

/// D-07 的提示文字。
const connectDeviceHint = '请在系统蓝牙设置中连接设备';

/// 手机蓝牙关着时的提示。
const bluetoothOffHint = '请打开手机蓝牙';

/// 没给蓝牙权限时的提示（Android 12+ 的权限名是“附近的设备”）。
const bluetoothUnauthorizedHint = '请允许 App 使用蓝牙（附近的设备）';

/// 手机不支持 BLE。
const bluetoothUnsupportedHint = '这台手机不支持低功耗蓝牙，无法控制播放器';

/// 没有在线设备时该提示什么、“去设置”去哪里：取决于手机蓝牙的状态。
class _Guide {
  const _Guide(this.hint, this.icon, this.open);

  factory _Guide.of(BluetoothStatus status) => switch (status) {
        BluetoothStatus.ready => _Guide(
            connectDeviceHint,
            Icons.bluetooth_searching_rounded,
            (s) => s.openBluetoothSettings(),
          ),
        BluetoothStatus.off => _Guide(
            bluetoothOffHint,
            Icons.bluetooth_disabled_rounded,
            (s) => s.openBluetoothSettings(),
          ),
        BluetoothStatus.unauthorized => _Guide(
            bluetoothUnauthorizedHint,
            Icons.lock_outline_rounded,
            (s) => s.openAppSettings(),
          ),
        BluetoothStatus.unsupported =>
          const _Guide(bluetoothUnsupportedHint, Icons.bluetooth_disabled_rounded, null),
      };

  final String hint;
  final IconData icon;

  /// “去设置”打开哪个设置页；null 表示没有可去的地方。
  final Future<void> Function(SystemSettings settings)? open;

  VoidCallback? onPressed(BuildContext context) {
    final open = this.open;
    return open == null ? null : () => open(context.read<SystemSettings>());
  }
}

_Guide _guideOf(BuildContext context) =>
    _Guide.of(context.select<DeviceViewModel, BluetoothStatus>((vm) => vm.bluetoothStatus));

/// 有历史设备但都不在线时，显示在设备卡片上方、设备列表顶部的提示条。
class ConnectDeviceBanner extends StatelessWidget {
  const ConnectDeviceBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final guide = _guideOf(context);
    final onPressed = guide.onPressed(context);
    return Container(
      padding: EdgeInsets.fromLTRB(14, 6, 6, onPressed == null ? 12 : 6),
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
              guide.hint,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
            ),
          ),
          if (onPressed != null) TextButton(onPressed: onPressed, child: const Text('去设置')),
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
    final guide = _guideOf(context);
    final onPressed = guide.onPressed(context);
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
              child: Icon(guide.icon, size: 40, color: AppColors.gold),
            ),
            const SizedBox(height: 24),
            Text(
              guide.hint,
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 8),
            Text(
              '连接后回到这里即可控制播放器',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
            ),
            if (onPressed != null) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: onPressed,
                icon: const Icon(Icons.settings_bluetooth_rounded),
                label: const Text('去设置'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

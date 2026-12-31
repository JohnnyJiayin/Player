import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../services/device_service.dart';
import '../services/system_settings.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';
import '../views/add_device_page.dart';

/// D-07 的提示文字。App 自己扫描 BLE 并连接，不用去系统设置里连（系统设置里连的是传统蓝牙音频）。
const connectDeviceHint = '请打开播放器，并放在手机附近';

/// 手机蓝牙关着时的提示。
const bluetoothOffHint = '请打开手机蓝牙';

/// 没给蓝牙权限时的提示（Android 12+ 的权限名是“附近的设备”）。
const bluetoothUnauthorizedHint = '请允许 App 使用蓝牙（附近的设备）';

/// 手机不支持 BLE。
const bluetoothUnsupportedHint = '这台手机不支持低功耗蓝牙，无法控制播放器';

/// 添加设备按钮的文字。
const addDeviceLabel = '添加设备';

/// 没有在线设备时该提示什么、按钮做什么：取决于手机蓝牙的状态。
class _Guide {
  const _Guide(this.hint, this.detail, this.icon, [this.action]);

  factory _Guide.of(BluetoothStatus status) => switch (status) {
        // 蓝牙可用时 App 一直在后台扫描，不用去设置；按钮是手动选设备。
        BluetoothStatus.ready => _Guide(
            connectDeviceHint,
            '正在搜索，找到后会自动连接；也可以手动添加',
            Icons.bluetooth_searching_rounded,
            _Action(
              addDeviceLabel,
              Icons.add_rounded,
              (c) => Navigator.of(c).push(AddDevicePage.route()),
              isAddDevice: true,
            ),
          ),
        BluetoothStatus.off => _Guide(
            bluetoothOffHint,
            '打开后会自动搜索并连接播放器',
            Icons.bluetooth_disabled_rounded,
            _Action('去设置', Icons.settings_bluetooth_rounded,
                (c) => c.read<SystemSettings>().openBluetoothSettings()),
          ),
        BluetoothStatus.unauthorized => _Guide(
            bluetoothUnauthorizedHint,
            '授权后会自动搜索并连接播放器',
            Icons.lock_outline_rounded,
            _Action('去设置', Icons.settings_bluetooth_rounded,
                (c) => c.read<SystemSettings>().openAppSettings()),
          ),
        BluetoothStatus.unsupported =>
          const _Guide(bluetoothUnsupportedHint, null, Icons.bluetooth_disabled_rounded),
      };

  final String hint;

  /// 空状态里主提示下面的说明。
  final String? detail;
  final IconData icon;

  /// 按钮；null 表示没有可做的。
  final _Action? action;
}

class _Action {
  const _Action(this.label, this.icon, this.run, {this.isAddDevice = false});

  final String label;
  final IconData icon;
  final void Function(BuildContext context) run;

  /// 是“添加设备”按钮（设备列表弹层里已经有一个，提示条上不再重复）。
  final bool isAddDevice;
}

_Guide _guideOf(BuildContext context) =>
    _Guide.of(context.select<DeviceViewModel, BluetoothStatus>((vm) => vm.bluetoothStatus));

/// 有历史设备但都不在线时，显示在设备卡片上方、设备列表顶部的提示条。
class ConnectDeviceBanner extends StatelessWidget {
  const ConnectDeviceBanner({super.key, this.showAddDevice = true});

  /// 显示“添加设备”按钮。设备列表弹层的标题栏已经有一个，那里传 false。
  final bool showAddDevice;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final guide = _guideOf(context);
    var action = guide.action;
    if (action != null && action.isAddDevice && !showAddDevice) action = null;
    return Container(
      padding: EdgeInsets.fromLTRB(14, 6, 6, action == null ? 12 : 6),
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
              context.tr(guide.hint),
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
            ),
          ),
          if (action != null)
            TextButton(onPressed: () => action!.run(context), child: Text(context.tr(action.label))),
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
    final action = guide.action;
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
              context.tr(guide.hint),
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(color: AppColors.textPrimary),
            ),
            if (guide.detail case final detail?) ...[
              const SizedBox(height: 8),
              Text(
                context.tr(detail),
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => action.run(context),
                icon: Icon(action.icon),
                label: Text(context.tr(action.label)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

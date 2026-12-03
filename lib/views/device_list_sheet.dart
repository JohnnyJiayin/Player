import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/battery_indicator.dart';
import '../widgets/status_dot.dart';

/// 从主页左上角打开的设备列表弹层。
Future<void> showDeviceListSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (_) => const DeviceListSheet(),
  );
}

class DeviceListSheet extends StatelessWidget {
  const DeviceListSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<DeviceViewModel>();
    final devices = vm.devices;
    final currentId = vm.currentDevice?.id;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              '我的设备',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: devices.length,
              separatorBuilder: (_, _) =>
                  const Divider(indent: 20, endIndent: 20),
              itemBuilder: (context, i) {
                final device = devices[i];
                return _DeviceTile(
                  device: device,
                  isCurrent: device.id == currentId,
                  onTap: () {
                    vm.selectDevice(device.id);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.isCurrent,
    required this.onTap,
  });

  final Device device;
  final bool isCurrent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final online = device.isOnline;

    return ListTile(
      selected: isCurrent,
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Icon(
        Icons.speaker_rounded,
        color: online ? AppColors.gold : AppColors.disabled,
      ),
      title: Text(
        device.name,
        style: textTheme.bodyLarge?.copyWith(
          color: online ? AppColors.textPrimary : AppColors.textSecondary,
          fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          children: [
            StatusDot(isOnline: online, size: 7),
            const SizedBox(width: 6),
            Text(
              '${online ? '在线' : '离线'} · ${device.serialNumber}',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BatteryIndicator(level: device.battery, active: online, compact: true),
          SizedBox(
            width: 32,
            child: isCurrent
                ? const Icon(Icons.check_rounded, color: AppColors.gold, size: 20)
                : null,
          ),
        ],
      ),
    );
  }
}

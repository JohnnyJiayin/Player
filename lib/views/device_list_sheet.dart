import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../models/device.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';
import 'add_device_page.dart';
import '../widgets/connect_device_guide.dart';
import '../widgets/device_problem_notice.dart';
import '../widgets/status_dot.dart';

/// 从主页左上角打开的设备列表弹层。打开时顺便重新找一遍设备（D-01）。
Future<void> showDeviceListSheet(BuildContext context) {
  context.read<DeviceViewModel>().refresh();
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
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('我的设备'),
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  // 关掉弹层再打开添加设备页；加好后回到主页就是这台设备。
                  onPressed: () => Navigator.of(context)
                    ..pop()
                    ..push(AddDevicePage.route()),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(context.tr(addDeviceLabel)),
                ),
              ],
            ),
          ),
          if (vm.hasNoOnlineDevice)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ConnectDeviceBanner(showAddDevice: false),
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
    final problem = device.problem;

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
            StatusDot(
              isOnline: online,
              size: 7,
              color: problem == null ? null : AppColors.gold,
            ),
            const SizedBox(width: 6),
            Text(
              problem != null
                  ? context.tr(DeviceProblemNotice.titleOf(problem))
                  : online
                      ? context.tr('在线')
                      : context.tr('离线'),
              style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      trailing: SizedBox(
        width: 32,
        child: isCurrent
            ? const Icon(Icons.check_rounded, color: AppColors.gold, size: 20)
            : null,
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device.dart';
import '../theme/app_theme.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/connect_device_guide.dart';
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
          if (vm.hasNoOnlineDevice)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ConnectDeviceBanner(),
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
    // 设了本地名称时，副标题带上蓝牙名称，方便对照。
    final status = online ? '在线' : '离线';
    final subtitle =
        device.localName == null ? status : '$status · ${device.name}';

    return ListTile(
      selected: isCurrent,
      onTap: onTap,
      contentPadding: const EdgeInsets.only(left: 20, right: 8),
      leading: Icon(
        Icons.speaker_rounded,
        color: online ? AppColors.gold : AppColors.disabled,
      ),
      title: Text(
        device.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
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
            Flexible(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall
                    ?.copyWith(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 24,
            child: isCurrent
                ? const Icon(Icons.check_rounded,
                    color: AppColors.gold, size: 20)
                : null,
          ),
          IconButton(
            tooltip: '重命名',
            icon: const Icon(Icons.edit_outlined, size: 20),
            color: AppColors.textSecondary,
            onPressed: () => _rename(context),
          ),
        ],
      ),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final vm = context.read<DeviceViewModel>();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(device: device),
    );
    if (name != null) await vm.renameDevice(device.id, name);
  }
}

/// 设备重命名（PRD D-10）。名称只保存在本机；清空后恢复显示蓝牙名称。
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.device});

  final Device device;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  static const _maxLength = 20;

  late final _controller = TextEditingController(text: widget.device.displayName)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.device.displayName.length,
    );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: _maxLength,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: widget.device.name,
          helperText: '只保存在本机。清空后显示蓝牙名称',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

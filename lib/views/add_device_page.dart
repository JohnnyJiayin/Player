import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../models/nearby_device.dart';
import '../services/device_service.dart';
import '../theme/app_theme.dart';
import '../viewmodels/add_device_view_model.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/connect_device_guide.dart';

/// 添加设备：列出附近所有 BLE 设备，用户自己选。名称是 FORMS 的排在最前面。
///
/// 选中后连接并握手，成功就回到上一页，这台设备成为当前设备；以后 App 会自动重连它。
class AddDevicePage extends StatefulWidget {
  const AddDevicePage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(
        builder: (context) => ChangeNotifierProvider(
          create: (c) => AddDeviceViewModel(c.read<DeviceService>())..scan(),
          child: const AddDevicePage(),
        ),
      );

  @override
  State<AddDevicePage> createState() => _AddDevicePageState();
}

class _AddDevicePageState extends State<AddDevicePage> {
  BluetoothStatus? _bluetooth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final status = Provider.of<DeviceViewModel>(context).bluetoothStatus;
    // 蓝牙刚打开 / 刚给了权限：重新搜索。
    if (_bluetooth != null && _bluetooth != status && status == BluetoothStatus.ready) {
      context.read<AddDeviceViewModel>().scan();
    }
    _bluetooth = status;
  }

  Future<void> _add(NearbyDevice device) async {
    final message = await context.read<AddDeviceViewModel>().add(device);
    if (!mounted) return;
    if (message == null) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.tr(message))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AddDeviceViewModel>();
    final bluetooth = _bluetooth ?? BluetoothStatus.ready;
    final textTheme = Theme.of(context).textTheme;
    final named = vm.namedDevices;
    final unnamed = vm.unnamedDevices;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('添加设备'))),
      body: SafeArea(
        child: bluetooth != BluetoothStatus.ready
            ? const NoDeviceEmptyState()
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  _ScanStatus(vm: vm),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(
                      context.tr('请打开播放器并放在手机附近。名称为 FORMS 的是播放器，排在最前面。'),
                      style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                  for (final d in named) _tile(d, vm),
                  if (unnamed.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: vm.toggleUnnamed,
                          child: Text(vm.showUnnamed
                              ? context.tr('收起没有名称的设备')
                              : context.tr('显示 {} 台没有名称的设备', unnamed.length)),
                        ),
                      ),
                    ),
                  if (vm.showUnnamed)
                    for (final d in unnamed) _tile(d, vm),
                  if (named.isEmpty && unnamed.isEmpty && !vm.isScanning)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
                      child: Text(
                        vm.scanFailed
                            ? context.tr(AddDeviceViewModel.scanFailedMessage)
                            : context.tr('附近没有找到蓝牙设备，请确认播放器已开机'),
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _tile(NearbyDevice d, AddDeviceViewModel vm) => _NearbyTile(
        device: d,
        connecting: vm.connectingId == d.id,
        onTap: vm.isConnecting ? null : () => _add(d),
      );
}

/// 顶部一行：正在搜索 / 搜索完成 + 重新搜索。
class _ScanStatus extends StatelessWidget {
  const _ScanStatus({required this.vm});

  final AddDeviceViewModel vm;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final style = textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            if (vm.isScanning) ...[
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(context.tr('正在搜索附近的蓝牙设备…'), style: style)),
            ] else if (vm.isConnecting)
              Text(context.tr('正在连接…'), style: style)
            else ...[
              Expanded(child: Text(context.tr('搜索完成'), style: style)),
              TextButton(onPressed: vm.scan, child: Text(context.tr('重新搜索'))),
            ],
          ],
        ),
      ),
    );
  }
}

class _NearbyTile extends StatelessWidget {
  const _NearbyTile({required this.device, required this.connecting, required this.onTap});

  final NearbyDevice device;
  final bool connecting;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final player = device.isPlayer;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Icon(
        player ? Icons.speaker_rounded : Icons.bluetooth_rounded,
        color: player ? AppColors.gold : AppColors.textSecondary,
      ),
      title: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            device.hasName ? device.name : context.tr('未命名设备'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyLarge?.copyWith(
              color: device.hasName ? AppColors.textPrimary : AppColors.textSecondary,
              fontWeight: player ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          if (player) _Tag(context.tr('播放器')),
          if (device.isAdded) _Tag(context.tr('已添加')),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          device.id,
          style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
        ),
      ),
      trailing: connecting
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold),
            )
          : _Signal(device.rssi),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AppColors.gold.withValues(alpha: 0.6)),
        ),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.gold),
        ),
      );
}

/// 信号强度：图标三档 + dBm 数值。
class _Signal extends StatelessWidget {
  const _Signal(this.rssi);

  final int? rssi;

  @override
  Widget build(BuildContext context) {
    final rssi = this.rssi;
    if (rssi == null) return const SizedBox.shrink();
    final icon = rssi >= -60
        ? Icons.signal_cellular_alt_rounded
        : rssi >= -75
            ? Icons.signal_cellular_alt_2_bar_rounded
            : Icons.signal_cellular_alt_1_bar_rounded;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: AppColors.textSecondary),
        Text(
          '$rssi dBm',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

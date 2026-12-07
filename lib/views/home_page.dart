import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ble/simulated_ble_central.dart';
import '../models/gain.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';
import '../viewmodels/chat_view_model.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/connect_device_guide.dart';
import '../widgets/device_card.dart';
import '../widgets/firmware_notice.dart';
import '../widgets/gain_knob.dart';
import '../widgets/lo_mode_switch.dart';
import '../widgets/low_battery.dart';
import '../widgets/mute_switch.dart';
import '../widgets/offline_guard.dart';
import '../widgets/volume_panel.dart';
import '../widgets/work_mode_switch.dart';
import 'device_list_sheet.dart';
import 'simulator_panel.dart';
import 'support_entry.dart';

/// 控制主页。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  /// 旋钮下沿到 LO 按钮的距离。
  static const double _knobToLoGap = 4;

  /// 旋钮三档，从左到右 L / M / H：L 在最左，M 在正中，H 在最右（C-02）。
  static final List<String> _gainLabels = [
    for (final g in Gain.values) g.label,
  ];

  /// 各档指示灯和指示线的颜色，顺序和 [_gainLabels] 一致。
  static final List<Color> _gainColors = [
    for (final g in Gain.values)
      switch (g) {
        Gain.low => AppColors.modeLow,
        Gain.mid => AppColors.modeMid,
        Gain.high => AppColors.modeHigh,
      },
  ];

  @override
  Widget build(BuildContext context) {
    // 未登录时不显示红点（L-01）。
    final signedIn = context.select<AuthViewModel, bool>((vm) => vm.isSignedIn);
    final hasUnread =
        context.select<ChatViewModel, bool>((vm) => vm.hasUnread) && signedIn;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '设备列表',
          icon: const Icon(Icons.speaker_group_outlined),
          onPressed: () => showDeviceListSheet(context),
        ),
        // 用模拟设备运行时（DEVICE=sim）：长按标题打开模拟器面板。
        title: context.read<SimulatedBleCentral?>() == null
            ? const Text('播放器控制')
            : GestureDetector(
                onLongPress: () => showSimulatorPanel(context),
                child: const Text('播放器控制 · 模拟'),
              ),
        actions: [
          IconButton(
            tooltip: '联系客服',
            icon: Badge(
              isLabelVisible: hasUnread,
              child: const Icon(Icons.chat_bubble_outline_rounded),
            ),
            onPressed: () => openSupport(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _CommandFailureListener(
          child: Consumer<DeviceViewModel>(
            builder: (context, vm, _) {
              // D-07：一台设备都没有时，控制区换成空状态。
              if (vm.hasNoDevice) return const NoDeviceEmptyState();
              final problem = vm.problem;
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  children: [
                    // D-03：设备报低电量时顶部横幅提示，同一次连接只弹一次。
                    if (vm.showLowBatteryBanner) ...[
                      LowBatteryBanner(
                        message: DeviceViewModel.lowBatteryMessage,
                        onClose: vm.dismissLowBatteryBanner,
                      ),
                      const SizedBox(height: 12),
                    ],
                    // D-07：只有历史离线设备时，设备卡片上方加提示条。
                    if (vm.hasNoOnlineDevice) ...[
                      const ConnectDeviceBanner(),
                      const SizedBox(height: 12),
                    ],
                    DeviceCard(device: vm.currentDevice, isLowBattery: vm.isLowBattery),
                    const SizedBox(height: 16),
                    // D-08：设备连上了但固件不支持控制时，控制区换成升级提示。
                    if (problem != null)
                      Expanded(child: DeviceProblemNotice(problem: problem))
                    else
                      ..._controls(vm),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// 工作模式（蓝牙 / USB）、增益旋钮和下方的 LO 开关、静音、音量。
  /// 设备离线时全部置灰，点击提示“设备已离线”（C-07）。
  /// LO 模式下旋钮置灰不能转（和离线时一样），音量不显示数字，刻度窗指针停在原来的音量、变暗、不能拖。
  List<Widget> _controls(DeviceViewModel vm) {
    final offline = !vm.canControl;
    return [
      // C-08：工作模式（蓝牙 / USB），在旋钮上方。
      OfflineGuard(
        isOffline: offline,
        child: _Dimmed(
          dimmed: offline,
          child: WorkModeSwitch(
            value: vm.workMode,
            enabled: !offline,
            onChanged: vm.setWorkMode,
          ),
        ),
      ),
      // 旋钮和紧贴在下面的 LO 按钮一起占据剩余空间、整体居中。旋钮按可用宽高取较小值，
      // 保证小屏也放得下，无需滚动（滚动视图会和旋钮的拖动手势抢手势）。
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(
              math.min(
                constraints.maxWidth,
                constraints.maxHeight - LoModeSwitch.size - _knobToLoGap,
              ),
              320.0,
            );
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 旋钮底下那段空白不占位置，LO 按钮紧贴底座。
                  Align(
                    alignment: Alignment.topCenter,
                    heightFactor: 1 - GainKnob.emptyBottom(size) / size,
                    child: OfflineGuard(
                      isOffline: offline,
                      child: GainKnob(
                        size: size,
                        labels: _gainLabels,
                        indicatorColors: _gainColors,
                        selectedIndex: vm.gain.index,
                        enabled: vm.canAdjustGain,
                        onChanged: (i) => vm.setGain(Gain.values[i]),
                      ),
                    ),
                  ),
                  const SizedBox(height: _knobToLoGap),
                  // C-02：旋钮下方的 LO 圆形按钮，按一下开、再按一下关。
                  OfflineGuard(
                    isOffline: offline,
                    child: _Dimmed(
                      dimmed: offline,
                      child: LoModeSwitch(
                        value: vm.isLineOut,
                        enabled: !offline,
                        onChanged: vm.setLoMode,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 12),
      OfflineGuard(
        isOffline: offline,
        child: _Dimmed(
          dimmed: offline,
          child: MuteSwitch(
            value: vm.isMuted,
            enabled: !offline,
            onChanged: vm.setMuted,
          ),
        ),
      ),
      const SizedBox(height: 16),
      OfflineGuard(
        isOffline: offline,
        child: _Dimmed(
          dimmed: offline,
          child: VolumePanel(
            value: vm.volume,
            dialValue: vm.sliderVolume,
            isMuted: vm.isMuted,
            isFixed: vm.isVolumeFixed,
            enabled: !offline,
            onChangeStart: (v) => vm.onVolumeChangeStart(v.toDouble()),
            onChanged: (v) => vm.onVolumeChanged(v.toDouble()),
            onChangeEnd: (v) => vm.onVolumeChangeEnd(v.toDouble()),
          ),
        ),
      ),
    ];
  }
}

/// C-06：指令失败时提示“设置失败，请重试”。界面上的值这时已经恢复成设备当前的值。
class _CommandFailureListener extends StatefulWidget {
  const _CommandFailureListener({required this.child});

  final Widget child;

  @override
  State<_CommandFailureListener> createState() => _CommandFailureListenerState();
}

class _CommandFailureListenerState extends State<_CommandFailureListener> {
  late final StreamSubscription<void> _sub;

  @override
  void initState() {
    super.initState();
    _sub = context.read<DeviceViewModel>().commandFailures.listen((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(DeviceViewModel.commandFailedMessage),
            duration: Duration(seconds: 2),
          ),
        );
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 离线时整块降到 40% 不透明度。
class _Dimmed extends StatelessWidget {
  const _Dimmed({required this.dimmed, required this.child});

  final bool dimmed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: dimmed ? AppColors.offlineOpacity : 1,
      child: child,
    );
  }
}

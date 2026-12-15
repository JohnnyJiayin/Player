import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ble/simulated_ble_central.dart';
import '../feature_flags.dart';
import '../models/gain.dart';
import '../protocol/ble_log.dart';
import '../services/device_service.dart';
import '../services/system_settings.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';
import '../viewmodels/chat_view_model.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/connect_device_guide.dart';
import '../widgets/device_card.dart';
import '../widgets/eq_panel.dart';
import '../widgets/device_problem_notice.dart';
import '../widgets/gain_knob.dart';
import '../widgets/lo_mode_switch.dart';
import '../widgets/low_battery.dart';
import '../widgets/mute_switch.dart';
import '../widgets/offline_guard.dart';
import '../widgets/volume_panel.dart';
import '../widgets/work_mode_switch.dart';
import 'ble_log_page.dart';
import 'device_list_sheet.dart';
import 'simulator_panel.dart';
import 'support_entry.dart';

/// 控制主页。
class HomePage extends StatelessWidget {
  const HomePage({super.key, this.showEq = FeatureFlags.eq, this.bleLog});

  /// 显示 EQ 页（控制页往上滑）。默认隐藏，见 [FeatureFlags.eq]。
  final bool showEq;

  /// 联调日志（`BLE_LOG=true` 时才有）。有的话标题栏多一个“BLE 日志”按钮。
  final BleLog? bleLog;

  /// 不知道设备有没有 EQ 时 EQ 页的提示。
  static const eqUnsupportedMessage = '当前设备不支持 EQ';

  /// 官网，点主页标题打开。
  static final websiteUrl = Uri.parse('https://www.audirect.cc');

  /// 浏览器打不开官网时的提示。
  static const websiteFailedMessage = '打不开网站，请稍后再试';

  static const _pagePadding = EdgeInsets.fromLTRB(20, 8, 20, 12);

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
        // 点标题打开官网。用模拟设备运行时（DEVICE=sim）：长按标题打开模拟器面板。
        title: Builder(builder: (context) {
          final simulated = context.read<SimulatedBleCentral?>() != null;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openWebsite(context),
            onLongPress: simulated ? () => showSimulatorPanel(context) : null,
            child: Text(simulated ? 'Audirect · 模拟' : 'Audirect'),
          );
        }),
        actions: [
          if (bleLog case final log?)
            IconButton(
              tooltip: 'BLE 日志',
              icon: const Icon(Icons.receipt_long_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BleLogPage(
                    log: log,
                    commands: switch (context.read<DeviceService>()) {
                      final BleDebugCommands c => c,
                      _ => null,
                    },
                  ),
                ),
              ),
            ),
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
              final header = [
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
              ];
              // EQ 隐藏时只有控制页。
              // D-08：设备连上了但固件不支持控制时，控制区换成升级提示，也没有 EQ 页。
              if (problem != null || !showEq) {
                return Padding(
                  padding: _pagePadding,
                  child: Column(
                    children: [
                      ...header,
                      if (problem != null)
                        Expanded(child: DeviceProblemNotice(problem: problem))
                      else
                        ..._controls(vm),
                    ],
                  ),
                );
              }
              // 控制页往上滑接 EQ 页。
              return _HomePager(
                controlsBuilder: (toEq) => Padding(
                  padding: _pagePadding,
                  child: Column(
                    children: [
                      ...header,
                      ..._controls(vm),
                      const SizedBox(height: 4),
                      _PageHint(label: 'EQ', down: true, onTap: toEq),
                    ],
                  ),
                ),
                eqBuilder: (toControls) => Padding(
                  padding: _pagePadding,
                  child: Column(
                    children: [
                      _PageHint(label: '返回控制', down: false, onTap: toControls),
                      const SizedBox(height: 8),
                      Expanded(child: _eq(vm)),
                    ],
                  ),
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
            // 数字和指针一样跟着手指变，松手后以设备回传为准。
            value: vm.sliderVolume,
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

  /// EQ 页的内容。设备离线时置灰，点击提示“设备已离线”；固件不支持 EQ 时显示升级提示。
  Widget _eq(DeviceViewModel vm) {
    final eq = vm.eq;
    if (eq == null) return const _EqUnsupported();
    final offline = !vm.canControl;
    return OfflineGuard(
      isOffline: offline,
      child: _Dimmed(
        dimmed: offline,
        child: EqPanel(
          eq: eq,
          enabled: vm.canAdjustEq,
          onReset: vm.resetEq,
          onChangeStart: vm.onEqChangeStart,
          onBandChanged: vm.onEqBandChanged,
          onChangeEnd: vm.onEqChangeEnd,
        ),
      ),
    );
  }

  Future<void> _openWebsite(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await context.read<SystemSettings>().openUrl(websiteUrl);
    if (opened) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text(websiteFailedMessage)));
  }
}

/// 控制页（第 1 页）往上滑翻到 EQ 页（第 2 页），整页吸附。
///
/// 两页里的旋钮、EQ 滑块自己先抢到手势：旋钮按下就接管（见 [GainKnob]），
/// EQ 竖向滑块和翻页同为竖向拖动，里层的先认领。所以翻页要在旋钮 / 滑块以外的地方滑，
/// 或者点页面底部 / 顶部的提示。
class _HomePager extends StatefulWidget {
  const _HomePager({required this.controlsBuilder, required this.eqBuilder});

  /// 参数是“翻到 EQ 页”。
  final Widget Function(VoidCallback toEq) controlsBuilder;

  /// 参数是“回到控制页”。
  final Widget Function(VoidCallback toControls) eqBuilder;

  @override
  State<_HomePager> createState() => _HomePagerState();
}

class _HomePagerState extends State<_HomePager> {
  final _controller = PageController();

  void _goTo(int page) => _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PageView(
      controller: _controller,
      scrollDirection: Axis.vertical,
      children: [
        widget.controlsBuilder(() => _goTo(1)),
        widget.eqBuilder(() => _goTo(0)),
      ],
    );
  }
}

/// 页面边缘的翻页提示：控制页底部“EQ ⌄”，EQ 页顶部“⌃ 返回控制”。点一下翻页。
class _PageHint extends StatelessWidget {
  const _PageHint({required this.label, required this.down, required this.onTap});

  final String label;
  final bool down;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      down ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded,
      size: 20,
      color: AppColors.textSecondary,
    );
    final text = Text(
      label,
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, letterSpacing: 1),
    );
    return Semantics(
      button: true,
      label: down ? '翻到 EQ' : '回到控制页',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: down ? [text, icon] : [icon, text],
          ),
        ),
      ),
    );
  }
}

/// 主页的 SnackBar 提示：
/// - C-06：指令失败时提示“设置失败，请重试”。界面上的值这时已经恢复成设备当前的值。
/// - 自动连上的设备不是 Forms、已断开时提示“请连接 Forms”。
class _CommandFailureListener extends StatefulWidget {
  const _CommandFailureListener({required this.child});

  final Widget child;

  @override
  State<_CommandFailureListener> createState() => _CommandFailureListenerState();
}

class _CommandFailureListenerState extends State<_CommandFailureListener> {
  late final List<StreamSubscription<void>> _subs;

  @override
  void initState() {
    super.initState();
    final vm = context.read<DeviceViewModel>();
    _subs = [
      vm.commandFailures.listen(
          (_) => _show(DeviceViewModel.commandFailedMessage, const Duration(seconds: 2))),
      vm.notFormsDetected.listen(
          (_) => _show(DeviceViewModel.notFormsMessage, const Duration(seconds: 4))),
    ];
  }

  void _show(String message, Duration duration) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: duration));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 设备固件不支持 EQ 时 EQ 页显示的提示。
class _EqUnsupported extends StatelessWidget {
  const _EqUnsupported();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.equalizer_rounded, size: 48, color: AppColors.disabled),
          SizedBox(height: 12),
          Text(
            HomePage.eqUnsupportedMessage,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14, height: 1.5),
          ),
        ],
      ),
    );
  }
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

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/output_mode.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';
import '../viewmodels/chat_view_model.dart';
import '../viewmodels/device_view_model.dart';
import '../widgets/connect_device_guide.dart';
import '../widgets/device_card.dart';
import '../widgets/gain_knob.dart';
import '../widgets/mute_switch.dart';
import '../widgets/offline_guard.dart';
import '../widgets/volume_panel.dart';
import 'chat_page.dart';
import 'device_list_sheet.dart';
import 'login_page.dart';

/// 控制主页。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static final List<String> _gainLabels = [
    for (final m in OutputMode.values) m.label,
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
        title: const Text('播放器控制'),
        actions: [
          IconButton(
            tooltip: '联系客服',
            icon: Badge(
              isLabelVisible: hasUnread,
              child: const Icon(Icons.chat_bubble_outline_rounded),
            ),
            // L-01：已登录直接进聊天页；未登录先进登录页，登录成功后再进聊天页。
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    context.read<AuthViewModel>().isSignedIn ? const ChatPage() : const LoginPage(),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Consumer<DeviceViewModel>(
          builder: (context, vm, _) {
            // D-07：一台设备都没有时，控制区换成空状态。
            if (vm.hasNoDevice) return const NoDeviceEmptyState();
            final offline = !vm.isOnline;
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                children: [
                  // D-07：只有历史离线设备时，设备卡片上方加提示条。
                  if (vm.hasNoOnlineDevice) ...[
                    const ConnectDeviceBanner(),
                    const SizedBox(height: 12),
                  ],
                  DeviceCard(device: vm.currentDevice),
                  const SizedBox(height: 16),
                  _SectionLabel(text: '增益', enabled: !offline),
                  // 旋钮占据剩余空间，按可用宽高取较小值，保证小屏也放得下，无需滚动
                  // （滚动视图会和旋钮的拖动手势抢手势）。
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final size = math.min(
                          math.min(constraints.maxWidth, constraints.maxHeight),
                          320.0,
                        );
                        return Center(
                          child: OfflineGuard(
                            isOffline: offline,
                            child: GainKnob(
                              size: size,
                              labels: _gainLabels,
                              selectedIndex: vm.outputMode.index,
                              enabled: !offline,
                              onChanged: (i) =>
                                  vm.setOutputMode(OutputMode.values[i]),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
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
                        enabled: !offline,
                        onChangeStart: (v) =>
                            vm.onVolumeChangeStart(v.toDouble()),
                        onChanged: (v) => vm.onVolumeChanged(v.toDouble()),
                        onChangeEnd: (v) => vm.onVolumeChangeEnd(v.toDouble()),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.text, required this.enabled});

  final String text;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: enabled ? AppColors.textSecondary : AppColors.disabled,
            letterSpacing: 4,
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

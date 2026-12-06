import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ble/simulated_ble_central.dart';
import '../models/output_mode.dart';
import '../models/output_target.dart';
import '../theme/app_theme.dart';

/// 模拟器面板：只在用模拟设备运行时（`--dart-define=DEVICE=sim`）能打开，
/// 用来在没有样机的时候手动验证断开、重连、设备按键、指令超时等情况（#22）。
Future<void> showSimulatorPanel(BuildContext context) {
  final simulator = context.read<SimulatedBleCentral?>();
  if (simulator == null) return Future.value();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _SimulatorPanel(simulator),
  );
}

class _SimulatorPanel extends StatefulWidget {
  const _SimulatorPanel(this.simulator);

  final SimulatedBleCentral simulator;

  @override
  State<_SimulatorPanel> createState() => _SimulatorPanelState();
}

class _SimulatorPanelState extends State<_SimulatorPanel> {
  SimulatedBleCentral get _sim => widget.simulator;

  /// 执行一个模拟操作，然后刷新面板。
  void _do(VoidCallback action) => setState(action);

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          children: [
            Text('设备模拟器', style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              '这里的操作相当于在设备上动手：关机、开机、按设备上的按键。',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            for (final p in _sim.peripherals) _tile(p, textTheme),
          ],
        ),
      ),
    );
  }

  Widget _tile(SimulatedPeripheral p, TextTheme textTheme) {
    final dsp = p.dsp;
    final status = dsp.status;
    final where = !p.poweredOn
        ? '已关机'
        : _sim.isConnected(p.id)
            ? 'App 已连接'
            : p.systemConnected
                ? '系统已连接'
                : '开机，未连接';
    final kind = !p.hasTransparentService || p.name != 'FORMS'
        ? '别家设备'
        : dsp.legacyFirmware
            ? '旧固件'
            : '固件 ${dsp.firmware}';

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${p.name}  ${p.id}', style: textTheme.bodyLarge),
          const SizedBox(height: 2),
          Text(
            '$kind · $where · ${dsp.outputTarget.label} · ${status.outputMode.label} / 硬件音量 ${status.volume}'
            '${status.isMuted ? ' / 静音' : ''}',
            style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (p.poweredOn)
                _action('关机', () => _sim.powerOff(p.id))
              else ...[
                _action('开机并在系统里连接', () => _sim.powerOn(p.id, systemConnected: true)),
                _action('只开机（靠扫描发现）', () => _sim.powerOn(p.id)),
              ],
              if (_sim.isConnected(p.id) && !dsp.legacyFirmware) ...[
                _action('音量键 +', () => dsp.pressVolumeKey(up: true)),
                _action('音量键 −', () => dsp.pressVolumeKey(up: false)),
                _action('静音键', () => dsp.pressButtons(muted: !status.isMuted)),
                _action(
                  '切换输出模式',
                  () => dsp.pressButtons(
                    outputMode: OutputMode
                        .values[(status.outputMode.index + 1) % OutputMode.values.length],
                  ),
                ),
                _action(
                  '切换 USB / 蓝牙',
                  () => dsp.switchOutput(dsp.outputTarget == OutputTarget.usb
                      ? OutputTarget.bluetooth
                      : OutputTarget.usb),
                ),
                _action('下一条指令不应答', () => dsp.dropReplies()),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(String label, VoidCallback action) => OutlinedButton(
        onPressed: () => _do(action),
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Text(label),
      );
}

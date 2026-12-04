import 'dart:async';

import 'package:flutter/material.dart';

import '../models/device_state.dart';
import '../theme/app_theme.dart';
import 'radio_dial_volume.dart';

/// 音量面板：居中数值 + 收音机刻度窗（0–16 级）+ 右下角的 −/+ 按钮。不带外层卡片。
///
/// [value] 是设备回传的音量（刻度窗上方居中的数字），[dialValue] 是刻度窗指针位置。
/// 静音时刻度窗降到 35% 不透明度且不可拖动，数字换成 MUTE，−/+ 不可用。
/// 离线时的整体置灰由外层处理，[enabled] 为 false 时 −/+ 也不可用。
///
/// −/+ 和拖动走同一组回调（开始 → 变化 → 结束），所以节流规则相同。
class VolumePanel extends StatelessWidget {
  const VolumePanel({
    super.key,
    required this.value,
    required this.dialValue,
    required this.isMuted,
    required this.enabled,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final int value;
  final int dialValue;
  final bool isMuted;
  final bool enabled;
  final ValueChanged<int> onChangeStart;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final adjustable = enabled && !isMuted;

    VolumeStepButton stepButton(int delta) => VolumeStepButton(
          delta: delta,
          value: dialValue,
          enabled: adjustable,
          onChangeStart: onChangeStart,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        );

    // 不加外层卡片：直接放在页面背景上，左右与上方设备卡片对齐。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 30,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: isMuted
                    ? const Text(
                        'MUTE',
                        key: ValueKey('mute'),
                        style: TextStyle(
                          color: AppColors.gold,
                          fontSize: 15,
                          letterSpacing: 4,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    : Text(
                        '$value',
                        key: const ValueKey('value'),
                        style: const TextStyle(
                          color: AppColors.gold,
                          fontSize: 22,
                          fontWeight: FontWeight.w300,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: isMuted ? AppColors.mutedDialOpacity : 1,
            child: IgnorePointer(
              ignoring: !adjustable,
              child: RadioDialVolume(
                value: dialValue,
                enabled: adjustable,
                onChangeStart: onChangeStart,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [stepButton(-1), const SizedBox(width: 12), stepButton(1)],
            ),
          ),
        ],
      ),
    );
  }
}

/// 音量 −/+ 小圆按钮：点一下 ±1 级，长按连续调节，到边界时置灰。
class VolumeStepButton extends StatefulWidget {
  const VolumeStepButton({
    super.key,
    required this.delta,
    required this.value,
    required this.enabled,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
    this.min = 0,
    this.max = DeviceState.maxVolume,
  });

  /// -1 是“−”，+1 是“+”。
  final int delta;

  /// 当前音量（刻度窗指针位置）。
  final int value;

  /// 外部是否允许调节（静音、离线时为 false）。
  final bool enabled;
  final ValueChanged<int> onChangeStart;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;
  final int min;
  final int max;

  static const double diameter = 32;

  /// 长按时每步的间隔。
  static const repeatInterval = Duration(milliseconds: 150);

  /// 能不能再往这个方向调：不可调或已到 0 / 16 时为 false，按钮置灰。
  bool get canStep => enabled && (delta < 0 ? value > min : value < max);

  @override
  State<VolumeStepButton> createState() => _VolumeStepButtonState();
}

class _VolumeStepButtonState extends State<VolumeStepButton> {
  Timer? _repeat;

  /// 长按中最后一次发出的值；null 表示没在长按。
  int? _holding;

  @override
  void didUpdateWidget(VolumeStepButton old) {
    super.didUpdateWidget(old);
    // 长按中变成不可用（静音、离线）：停下并收尾。
    if (_holding != null && !widget.enabled) _endHold();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  int _next(int from) => (from + widget.delta).clamp(widget.min, widget.max);

  void _tap() {
    if (!widget.canStep) return;
    final v = _next(widget.value);
    widget.onChangeStart(v);
    widget.onChanged(v);
    widget.onChangeEnd(v);
  }

  void _startHold() {
    if (!widget.canStep) return;
    final v = _next(widget.value);
    _holding = v;
    widget.onChangeStart(v);
    widget.onChanged(v);
    _repeat = Timer.periodic(VolumeStepButton.repeatInterval, (_) {
      final from = _holding;
      if (from == null) return;
      final v = _next(from);
      if (v == from) return; // 到边界了，等松手
      _holding = v;
      widget.onChanged(v);
    });
  }

  void _endHold() {
    _repeat?.cancel();
    _repeat = null;
    final v = _holding;
    _holding = null;
    if (v != null) widget.onChangeEnd(v);
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.canStep || _holding != null;
    final increase = widget.delta > 0;
    return Semantics(
      button: true,
      enabled: active,
      label: increase ? '增大音量' : '减小音量',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.canStep ? _tap : null,
        onLongPressStart: widget.canStep ? (_) => _startHold() : null,
        onLongPressEnd: (_) => _endHold(),
        onLongPressCancel: _endHold,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: VolumeStepButton.diameter,
          height: VolumeStepButton.diameter,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.divider),
          ),
          child: Icon(
            increase ? Icons.add_rounded : Icons.remove_rounded,
            size: 18,
            color: active ? AppColors.gold : AppColors.disabled,
          ),
        ),
      ),
    );
  }
}

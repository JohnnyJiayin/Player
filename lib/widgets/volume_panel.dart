import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'radio_dial_volume.dart';

/// 音量面板：居中数值 + 收音机刻度窗。不带外层卡片。
///
/// [value] 是刻度窗上方居中的数字，[dialValue] 是刻度窗指针位置。主页上两者都是 `sliderVolume`：
/// 拖动时跟着手指变，松手后以设备回传为准。
/// 静音时刻度窗降到 35% 不透明度且不可拖动，数字换成 MUTE。
/// [isFixed]（LO 输出，音量固定）时刻度窗同样变暗、不可拖动，不显示数字（音量完全不能调，数字没有意义）；
/// 数字那一行的高度保留，刻度窗不跳。
/// 离线时的整体置灰由外层处理。
class VolumePanel extends StatelessWidget {
  const VolumePanel({
    super.key,
    required this.value,
    required this.dialValue,
    required this.isMuted,
    this.isFixed = false,
    required this.enabled,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final int value;
  final int dialValue;
  final bool isMuted;

  /// 音量固定、不能调（LO 输出）。
  final bool isFixed;
  final bool enabled;
  final ValueChanged<int> onChangeStart;
  final ValueChanged<int> onChanged;
  final ValueChanged<int> onChangeEnd;

  /// 音量超过这个值时，数字和刻度窗指针为红色；不超过时为绿色。
  static const int warningAbove = 80;

  @override
  Widget build(BuildContext context) {
    final adjustable = enabled && !isMuted && !isFixed;

    // 不加外层卡片：直接放在页面背景上，左右与上方设备卡片对齐。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 30,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedSwitcher(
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
                      : isFixed
                          ? const SizedBox.shrink(key: ValueKey('fixed'))
                          : AnimatedDefaultTextStyle(
                              key: const ValueKey('value'),
                              duration: const Duration(milliseconds: 180),
                              style: TextStyle(
                                color: value > warningAbove
                                    ? AppColors.volumeWarning
                                    : AppColors.volumeNormal,
                                fontSize: 22,
                                fontWeight: FontWeight.w300,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                              child: Text('$value'),
                            ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: isMuted || isFixed ? AppColors.mutedDialOpacity : 1,
            child: IgnorePointer(
              ignoring: !adjustable,
              child: RadioDialVolume(
                value: dialValue,
                enabled: adjustable,
                warningAbove: warningAbove,
                onChangeStart: onChangeStart,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

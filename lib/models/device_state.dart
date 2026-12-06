import 'package:flutter/foundation.dart';

import 'output_mode.dart';
import 'output_target.dart';

/// 界面上的控制状态：输出模式、音量、静音、输出方式（USB / 蓝牙）。
///
/// 音量是界面刻度 0–100，不是协议里的硬件音量 0–64：两者由 Service 换算（见 `protocol/volume_scale.dart`），
/// 协议层用自己的 `DeviceStatus`。
@immutable
class DeviceState {
  const DeviceState({
    required this.outputMode,
    required this.volume,
    required this.isMuted,
    this.outputTarget = OutputTarget.usb,
  }) : assert(volume >= 0 && volume <= maxVolume);

  const DeviceState.initial()
      : outputMode = OutputMode.mid,
        volume = 50,
        isMuted = false,
        outputTarget = OutputTarget.usb;

  /// 界面音量 0–100。
  static const maxVolume = 100;

  final OutputMode outputMode;

  /// 界面音量，0–[maxVolume]。
  final int volume;
  final bool isMuted;

  /// 输出方式。连上设备时从 GET_STATE 读到，之后以 SET_OUTPUT 应答和 NOTIFY_STATE 上报为准；
  /// 旧固件不报这个字段时沿用这台设备上次已知的值（没有就是 USB）。
  final OutputTarget outputTarget;

  DeviceState copyWith({
    OutputMode? outputMode,
    int? volume,
    bool? isMuted,
    OutputTarget? outputTarget,
  }) {
    return DeviceState(
      outputMode: outputMode ?? this.outputMode,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      outputTarget: outputTarget ?? this.outputTarget,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceState &&
      other.outputMode == outputMode &&
      other.volume == volume &&
      other.isMuted == isMuted &&
      other.outputTarget == outputTarget;

  @override
  int get hashCode => Object.hash(outputMode, volume, isMuted, outputTarget);

  @override
  String toString() => 'DeviceState(mode: ${outputMode.label}, volume: $volume, '
      'muted: $isMuted, output: ${outputTarget.name})';
}

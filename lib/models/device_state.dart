import 'package:flutter/foundation.dart';

import 'output_mode.dart';

/// 设备回传的控制状态：输出模式、音量、静音（协议 v0.2 的 GET_STATE / NOTIFY_STATE）。
@immutable
class DeviceState {
  const DeviceState({
    required this.outputMode,
    required this.volume,
    required this.isMuted,
  }) : assert(volume >= 0 && volume <= maxVolume);

  const DeviceState.initial()
      : outputMode = OutputMode.mid,
        volume = initialVolume,
        isMuted = false;

  /// 音量 0–16 级，直接对应硬件级数（PRD C-03）。
  static const maxVolume = 16;
  static const initialVolume = 8;

  final OutputMode outputMode;

  /// 音量，0–[maxVolume] 级。
  final int volume;
  final bool isMuted;

  DeviceState copyWith({OutputMode? outputMode, int? volume, bool? isMuted}) {
    return DeviceState(
      outputMode: outputMode ?? this.outputMode,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceState &&
      other.outputMode == outputMode &&
      other.volume == volume &&
      other.isMuted == isMuted;

  @override
  int get hashCode => Object.hash(outputMode, volume, isMuted);

  @override
  String toString() =>
      'DeviceState(mode: ${outputMode.label}, volume: $volume, muted: $isMuted)';
}

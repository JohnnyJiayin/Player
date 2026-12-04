import 'package:flutter/foundation.dart';

import 'output_mode.dart';

/// 界面上的控制状态：输出模式、音量、静音。
///
/// 音量是界面刻度 0–100，不是协议里的硬件音量 0–64：两者由 Service 换算（见 `protocol/volume_scale.dart`），
/// 协议层用自己的 `DeviceStatus`。
@immutable
class DeviceState {
  const DeviceState({
    required this.outputMode,
    required this.volume,
    required this.isMuted,
  }) : assert(volume >= 0 && volume <= maxVolume);

  const DeviceState.initial()
      : outputMode = OutputMode.mid,
        volume = 50,
        isMuted = false;

  /// 界面音量 0–100。
  static const maxVolume = 100;

  final OutputMode outputMode;

  /// 界面音量，0–[maxVolume]。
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

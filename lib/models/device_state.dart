import 'package:flutter/foundation.dart';

import 'gain_level.dart';

/// 设备回传的播放状态。
@immutable
class DeviceState {
  const DeviceState({
    required this.gain,
    required this.volume,
    required this.isMuted,
  }) : assert(volume >= 0 && volume <= 100);

  const DeviceState.initial()
      : gain = GainLevel.mid,
        volume = 50,
        isMuted = false;

  final GainLevel gain;

  /// 音量，0–100。
  final int volume;
  final bool isMuted;

  DeviceState copyWith({GainLevel? gain, int? volume, bool? isMuted}) {
    return DeviceState(
      gain: gain ?? this.gain,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceState &&
      other.gain == gain &&
      other.volume == volume &&
      other.isMuted == isMuted;

  @override
  int get hashCode => Object.hash(gain, volume, isMuted);

  @override
  String toString() =>
      'DeviceState(gain: ${gain.label}, volume: $volume, muted: $isMuted)';
}

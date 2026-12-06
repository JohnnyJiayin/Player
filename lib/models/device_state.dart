import 'package:flutter/foundation.dart';

import 'gain.dart';
import 'output_mode.dart';
import 'work_mode.dart';

/// 界面上的设备状态（协议 v0.4）：增益、LO 模式、音量、静音、工作模式、低电量。
///
/// 音量是界面刻度 0–100，不是协议里的硬件音量 0–64：两者由 Service 换算（见 `protocol/volume_scale.dart`），
/// 协议层用自己的 `DeviceStatus`。
@immutable
class DeviceState {
  const DeviceState({
    required this.gain,
    required this.volume,
    required this.isMuted,
    this.isLineOut = false,
    this.workMode = WorkMode.usb,
    this.isLowBattery = false,
  }) : assert(volume >= 0 && volume <= maxVolume);

  const DeviceState.initial()
      : gain = Gain.mid,
        volume = 50,
        isMuted = false,
        isLineOut = false,
        workMode = WorkMode.usb,
        isLowBattery = false;

  /// 界面音量 0–100。
  static const maxVolume = 100;

  /// 增益档位 L / M / H。LO 模式下是设备报的 gain（协议第 9 节待确认，建议是切到 LO 前的档位）。
  final Gain gain;

  /// LO 模式（协议 lo_mode = `01`）。为 true 时旋钮停在 LO 档。
  final bool isLineOut;

  /// 界面音量，0–[maxVolume]。
  final int volume;
  final bool isMuted;

  /// 工作模式 USB / 蓝牙（PRD C-08），以设备回传为准。
  final WorkMode workMode;

  /// 设备报了低电量（PRD D-03）。设备不提供电量百分比。
  final bool isLowBattery;

  /// 旋钮所在的档位：LO 模式下是 LO，否则是 [gain]。
  OutputMode get outputMode => OutputMode.of(gain, isLineOut: isLineOut);

  DeviceState copyWith({
    Gain? gain,
    bool? isLineOut,
    int? volume,
    bool? isMuted,
    WorkMode? workMode,
    bool? isLowBattery,
  }) {
    return DeviceState(
      gain: gain ?? this.gain,
      isLineOut: isLineOut ?? this.isLineOut,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      workMode: workMode ?? this.workMode,
      isLowBattery: isLowBattery ?? this.isLowBattery,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceState &&
      other.gain == gain &&
      other.isLineOut == isLineOut &&
      other.volume == volume &&
      other.isMuted == isMuted &&
      other.workMode == workMode &&
      other.isLowBattery == isLowBattery;

  @override
  int get hashCode => Object.hash(gain, isLineOut, volume, isMuted, workMode, isLowBattery);

  @override
  String toString() => 'DeviceState(gain: ${gain.label}, lo: $isLineOut, volume: $volume, '
      'muted: $isMuted, work: ${workMode.name}, lowBattery: $isLowBattery)';
}

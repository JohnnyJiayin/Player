import 'package:flutter/foundation.dart';

import 'eq_settings.dart';
import 'gain.dart';
import 'work_mode.dart';

/// 界面上的设备状态：增益、LO 模式、音量、静音、工作模式、低电量、EQ。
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
    this.eq,
  }) : assert(volume >= 0 && volume <= maxVolume);

  const DeviceState.initial()
      : gain = Gain.mid,
        volume = 50,
        isMuted = false,
        isLineOut = false,
        workMode = WorkMode.usb,
        isLowBattery = false,
        eq = null;

  /// 界面音量 0–100。
  static const maxVolume = 100;

  /// 增益档位 L / M / H，就是旋钮的档位。LO 模式下旋钮置灰，仍停在设备报的 gain 上
  /// （协议第 9 节待确认，建议是切到 LO 前的档位）。
  final Gain gain;

  /// LO 模式（协议 lo_mode = `01`），旋钮下方 LO 开关的 LO 一侧。为 true 时旋钮置灰不能转。
  final bool isLineOut;

  /// 界面音量，0–[maxVolume]。
  final int volume;
  final bool isMuted;

  /// 工作模式 USB / 蓝牙（PRD C-08），以设备回传为准。
  final WorkMode workMode;

  /// 设备报了低电量（PRD D-03）。设备不提供电量百分比。
  final bool isLowBattery;

  /// 设备的 EQ（10 个频点）。GET_STATE / NOTIFY_STATE 每次只带一个频点，由 Service 拼到这条曲线上。
  /// 为 null 表示不知道设备有没有 EQ（EQ 页提示不支持）。EQ 界面目前隐藏（`FeatureFlags.eq`）。
  final EqSettings? eq;

  DeviceState copyWith({
    Gain? gain,
    bool? isLineOut,
    int? volume,
    bool? isMuted,
    WorkMode? workMode,
    bool? isLowBattery,
    EqSettings? Function()? eq,
  }) {
    return DeviceState(
      gain: gain ?? this.gain,
      isLineOut: isLineOut ?? this.isLineOut,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      workMode: workMode ?? this.workMode,
      isLowBattery: isLowBattery ?? this.isLowBattery,
      eq: eq != null ? eq() : this.eq,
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
      other.isLowBattery == isLowBattery &&
      other.eq == eq;

  @override
  int get hashCode => Object.hash(gain, isLineOut, volume, isMuted, workMode, isLowBattery, eq);

  @override
  String toString() => 'DeviceState(gain: ${gain.label}, lo: $isLineOut, volume: $volume, '
      'muted: $isMuted, work: ${workMode.name}, lowBattery: $isLowBattery, eq: $eq)';
}

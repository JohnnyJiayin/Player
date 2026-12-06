import 'package:flutter/foundation.dart';

import '../models/output_mode.dart';
import '../models/output_target.dart';
import 'protocol_constants.dart';

/// 各条指令的数据部分（第 5、6 节）和 App 模型之间的转换。
///
/// 解码失败（长度不对、取值不在定义里）一律抛 [FormatException]。

// ---------------------------------------------------------------- 共用取值

/// 输出模式（协议字段 gain）编码：00 = 增益 L，01 = 增益 M，02 = 增益 H，03 = LO 输出。
/// LO 和 L/M/H 互斥，同一时间只能是其中一个（第 5 节，Q3）。
/// 显式映射，不依赖 [OutputMode] 的声明顺序。
abstract final class OutputModeCodec {
  static int encode(OutputMode mode) => switch (mode) {
        OutputMode.low => 0x00,
        OutputMode.mid => 0x01,
        OutputMode.high => 0x02,
        OutputMode.lineOut => 0x03,
      };

  static OutputMode decode(int code) => switch (code) {
        0x00 => OutputMode.low,
        0x01 => OutputMode.mid,
        0x02 => OutputMode.high,
        0x03 => OutputMode.lineOut,
        _ => throw FormatException('未知的输出模式编码', code),
      };
}

/// 输出方式编码：00 = USB，01 = 蓝牙（SET_OUTPUT，以及 GET_STATE / NOTIFY_STATE 的第 4 个字段）。
/// 显式映射，不依赖 [OutputTarget] 的声明顺序。
abstract final class OutputTargetCodec {
  static int encode(OutputTarget target) => switch (target) {
        OutputTarget.usb => 0x00,
        OutputTarget.bluetooth => 0x01,
      };

  static OutputTarget decode(int code) => switch (code) {
        0x00 => OutputTarget.usb,
        0x01 => OutputTarget.bluetooth,
        _ => throw FormatException('未知的输出方式编码', code),
      };

  /// SET_OUTPUT 应答去掉状态码之后：1 字节，切换后的实际输出方式。
  static OutputTarget decodeData(List<int> data) {
    _expectLength(data, 1, 'SET_OUTPUT');
    return decode(data[0]);
  }
}

/// 音量 0–64（`00`–`40`），就是硬件内部音量；超出时设备回状态码 01（5.4）。
int _volume(int v) {
  if (v > Protocol.maxVolume) throw FormatException('音量超出 0–${Protocol.maxVolume}', v);
  return v;
}

bool _flag(int v, String field) => switch (v) {
      0x00 => false,
      0x01 => true,
      _ => throw FormatException('$field 只能是 00 或 01', v),
    };

void _expectLength(List<int> data, int length, String what) {
  if (data.length != length) {
    throw FormatException('$what 的数据应为 $length 字节，实际 ${data.length} 字节');
  }
}

// ---------------------------------------------------------------- 5.1 GET_DEVICE_INFO

@immutable
class FirmwareVersion implements Comparable<FirmwareVersion> {
  const FirmwareVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(FirmwareVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator <(FirmwareVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is FirmwareVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

@immutable
class DeviceInfo {
  const DeviceInfo({
    required this.protocolVersion,
    required this.modelCode,
    required this.firmware,
  });

  /// 设备支持的协议版本。
  final int protocolVersion;

  /// 原始型号编码；不是我方型号时 [model] 为 null。
  final int modelCode;
  final FirmwareVersion firmware;

  DeviceModel? get model => DeviceModel.fromCode(modelCode);

  /// 应答数据去掉状态码之后的 5 字节：protocol, model, fw_major, fw_minor, fw_patch。
  static DeviceInfo decode(List<int> data) {
    _expectLength(data, 5, 'GET_DEVICE_INFO');
    return DeviceInfo(
      protocolVersion: data[0],
      modelCode: data[1],
      firmware: FirmwareVersion(data[2], data[3], data[4]),
    );
  }

  List<int> encode() => [
        protocolVersion,
        modelCode,
        firmware.major,
        firmware.minor,
        firmware.patch,
      ];

  @override
  bool operator ==(Object other) =>
      other is DeviceInfo &&
      other.protocolVersion == protocolVersion &&
      other.modelCode == modelCode &&
      other.firmware == firmware;

  @override
  int get hashCode => Object.hash(protocolVersion, modelCode, firmware);

  @override
  String toString() =>
      'DeviceInfo(protocol: $protocolVersion, model: ${model?.displayName ?? modelCode}, fw: $firmware)';
}

// ---------------------------------------------------------------- 5.2 GET_STATE

/// 协议里的控制状态：gain（输出模式）、volume（硬件音量 0–64）、mute，以及 output（输出方式）。
///
/// GET_STATE 应答去掉状态码之后（5.2）和 NOTIFY_STATE 上报（6.1）是同样的字段：
/// - 新固件 4 字节：gain、volume、mute、output
/// - 旧固件 3 字节：没有 output，[outputTarget] 为 null（App 沿用上次已知的值）
/// 界面用的是 0–100 的 `DeviceState`，由 Service 用 `volume_scale.dart` 换算，这里不转。
@immutable
class DeviceStatus {
  const DeviceStatus({
    required this.outputMode,
    required this.volume,
    required this.isMuted,
    this.outputTarget,
  });

  final OutputMode outputMode;

  /// 硬件音量 0–64。
  final int volume;
  final bool isMuted;

  /// 输出方式；旧固件不报这个字段时为 null。
  final OutputTarget? outputTarget;

  DeviceStatus copyWith({
    OutputMode? outputMode,
    int? volume,
    bool? isMuted,
    OutputTarget? outputTarget,
  }) {
    return DeviceStatus(
      outputMode: outputMode ?? this.outputMode,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      outputTarget: outputTarget ?? this.outputTarget,
    );
  }

  static DeviceStatus decode(List<int> data) {
    if (data.length != 3 && data.length != 4) {
      throw FormatException('GET_STATE / NOTIFY_STATE 的数据应为 3 或 4 字节，实际 ${data.length} 字节');
    }
    return DeviceStatus(
      outputMode: OutputModeCodec.decode(data[0]),
      volume: _volume(data[1]),
      isMuted: _flag(data[2], 'mute'),
      outputTarget: data.length == 4 ? OutputTargetCodec.decode(data[3]) : null,
    );
  }

  /// [outputTarget] 为 null 时编成旧固件的 3 字节格式。
  List<int> encode() => [
        OutputModeCodec.encode(outputMode),
        volume,
        isMuted ? 1 : 0,
        if (outputTarget case final t?) OutputTargetCodec.encode(t),
      ];

  @override
  bool operator ==(Object other) =>
      other is DeviceStatus &&
      other.outputMode == outputMode &&
      other.volume == volume &&
      other.isMuted == isMuted &&
      other.outputTarget == outputTarget;

  @override
  int get hashCode => Object.hash(outputMode, volume, isMuted, outputTarget);

  @override
  String toString() => 'DeviceStatus(mode: ${outputMode.label}, level: $volume, '
      'muted: $isMuted, output: ${outputTarget?.name ?? '-'})';
}

// ---------------------------------------------------------------- 5.3 SET_GAIN

/// SET_GAIN 应答去掉状态码之后：切换后的实际输出模式（应答共 2 字节：status、gain）。
/// 增益和音量互相独立，应答里没有音量（Q2）。
abstract final class GainAckCodec {
  static OutputMode decode(List<int> data) {
    _expectLength(data, 1, 'SET_GAIN');
    return OutputModeCodec.decode(data[0]);
  }
}

// ---------------------------------------------------------------- 5.4 / 5.5

abstract final class VolumeCodec {
  static int decode(List<int> data) {
    _expectLength(data, 1, 'SET_VOLUME');
    return _volume(data[0]);
  }
}

abstract final class MuteCodec {
  static bool decode(List<int> data) {
    _expectLength(data, 1, 'SET_MUTE');
    return _flag(data[0], 'mute');
  }
}

// ---------------------------------------------------------------- 6 主动上报

/// 设备主动上报的内容（第 6 节）。只有 NOTIFY_STATE 一种，输出方式也在里面。
sealed class DeviceNotification {
  const DeviceNotification();

  /// 解码一帧上报；[cmd] 不是上报指令码时返回 null。
  static DeviceNotification? decode(int cmd, List<int> data) => switch (cmd) {
        Cmd.notifyState => StateChanged.decode(data),
        _ => null,
      };
}

/// 6.1 NOTIFY_STATE：设备上改变了输出模式、音量、静音或输出方式（USB / 蓝牙）。
class StateChanged extends DeviceNotification {
  const StateChanged(this.status);

  final DeviceStatus status;

  static StateChanged decode(List<int> data) => StateChanged(DeviceStatus.decode(data));

  @override
  String toString() => 'StateChanged($status)';
}

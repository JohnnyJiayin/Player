import 'package:flutter/foundation.dart';

import '../models/device_state.dart';
import '../models/output_mode.dart';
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

/// 音量 0–16（`00`–`10`），直接对应硬件级数；超出时设备回状态码 01（5.4）。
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

/// 控制状态的 3 个字段：gain（输出模式）、volume（0–16 级）、mute。
///
/// GET_STATE 应答去掉状态码之后（5.2，应答共 4 字节：status、gain、volume、mute）
/// 和 NOTIFY_STATE 上报（6.1）都是这个格式。
abstract final class StateCodec {
  static DeviceState decode(List<int> data) {
    _expectLength(data, 3, 'GET_STATE / NOTIFY_STATE');
    return DeviceState(
      outputMode: OutputModeCodec.decode(data[0]),
      volume: _volume(data[1]),
      isMuted: _flag(data[2], 'mute'),
    );
  }

  static List<int> encode(DeviceState s) =>
      [OutputModeCodec.encode(s.outputMode), s.volume, s.isMuted ? 1 : 0];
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

/// 设备主动上报的内容（第 6 节）。v0.2 只有 NOTIFY_STATE 一种。
sealed class DeviceNotification {
  const DeviceNotification();

  /// 解码一帧上报；[cmd] 不是上报指令码时返回 null。
  static DeviceNotification? decode(int cmd, List<int> data) => switch (cmd) {
        Cmd.notifyState => StateChanged.decode(data),
        _ => null,
      };
}

/// 6.1 NOTIFY_STATE：设备上的物理按键改变了输出模式、音量或静音。
class StateChanged extends DeviceNotification {
  const StateChanged(this.state);

  final DeviceState state;

  static StateChanged decode(List<int> data) => StateChanged(StateCodec.decode(data));

  @override
  String toString() => 'StateChanged($state)';
}

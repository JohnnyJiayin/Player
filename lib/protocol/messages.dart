import 'package:flutter/foundation.dart';

import '../models/device_state.dart';
import '../models/gain_level.dart';
import 'protocol_constants.dart';

/// 各条指令的数据部分（第 5、6 节）和 App 模型之间的转换。
///
/// 解码失败（长度不对、取值不在定义里）一律抛 [FormatException]。

// ---------------------------------------------------------------- 共用取值

/// 增益编码：00 = L，01 = M，02 = H，03 = LO。
/// 显式映射，不依赖 [GainLevel] 的声明顺序。
abstract final class GainCodec {
  static int encode(GainLevel gain) => switch (gain) {
        GainLevel.low => 0x00,
        GainLevel.mid => 0x01,
        GainLevel.high => 0x02,
        GainLevel.lo => 0x03,
      };

  static GainLevel decode(int code) => switch (code) {
        0x00 => GainLevel.low,
        0x01 => GainLevel.mid,
        0x02 => GainLevel.high,
        0x03 => GainLevel.lo,
        _ => throw FormatException('未知的增益编码', code),
      };
}

int _volume(int v) {
  if (v > Protocol.maxVolume) throw FormatException('音量超出 0–100', v);
  return v;
}

bool _flag(int v, String field) => switch (v) {
      0x00 => false,
      0x01 => true,
      _ => throw FormatException('$field 只能是 00 或 01', v),
    };

/// 电量：00–64 为百分比，FF 为未知。
int? _battery(int v) {
  if (v == 0xFF) return null;
  if (v > 100) throw FormatException('电量超出 0–100', v);
  return v;
}

/// 充电：00 未充电，01 充电中，FF 未知。
bool? _charging(int v) => v == 0xFF ? null : _flag(v, 'charging');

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

// ---------------------------------------------------------------- 5.2 GET_SERIAL

abstract final class SerialCodec {
  /// 序列号是 1–12 个 ASCII 可见字符。
  static String decode(List<int> data) {
    if (data.isEmpty || data.length > Protocol.maxSerialLength) {
      throw FormatException('序列号长度应为 1–${Protocol.maxSerialLength}', data.length);
    }
    for (final c in data) {
      if (c < 0x20 || c > 0x7E) throw FormatException('序列号包含非 ASCII 可见字符', c);
    }
    return String.fromCharCodes(data);
  }

  static List<int> encode(String serial) {
    final bytes = serial.codeUnits;
    decode(bytes); // 同样的校验规则
    return bytes;
  }
}

// ---------------------------------------------------------------- 5.3 GET_STATE

/// GET_STATE 应答：增益、音量、静音、电量、充电状态。
@immutable
class DeviceStatus {
  const DeviceStatus({
    required this.gain,
    required this.volume,
    required this.isMuted,
    this.battery,
    this.isCharging,
  });

  final GainLevel gain;
  final int volume;
  final bool isMuted;

  /// 电量百分比；设备报告“未知”时为 null。
  final int? battery;

  /// 设备报告“未知”时为 null。
  final bool? isCharging;

  DeviceState toDeviceState() =>
      DeviceState(gain: gain, volume: volume, isMuted: isMuted);

  DeviceStatus copyWith({
    GainLevel? gain,
    int? volume,
    bool? isMuted,
    int? battery,
    bool? isCharging,
  }) {
    return DeviceStatus(
      gain: gain ?? this.gain,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      battery: battery ?? this.battery,
      isCharging: isCharging ?? this.isCharging,
    );
  }

  /// 数据去掉状态码之后的 5 字节：gain, volume, mute, battery, charging。
  static DeviceStatus decode(List<int> data) {
    _expectLength(data, 5, 'GET_STATE');
    return DeviceStatus(
      gain: GainCodec.decode(data[0]),
      volume: _volume(data[1]),
      isMuted: _flag(data[2], 'mute'),
      battery: _battery(data[3]),
      isCharging: _charging(data[4]),
    );
  }

  List<int> encode() => [
        GainCodec.encode(gain),
        volume,
        isMuted ? 1 : 0,
        battery ?? 0xFF,
        switch (isCharging) { null => 0xFF, true => 1, false => 0 },
      ];

  @override
  bool operator ==(Object other) =>
      other is DeviceStatus &&
      other.gain == gain &&
      other.volume == volume &&
      other.isMuted == isMuted &&
      other.battery == battery &&
      other.isCharging == isCharging;

  @override
  int get hashCode => Object.hash(gain, volume, isMuted, battery, isCharging);

  @override
  String toString() => 'DeviceStatus(gain: ${gain.label}, volume: $volume, '
      'muted: $isMuted, battery: $battery, charging: $isCharging)';
}

// ---------------------------------------------------------------- 5.4 SET_GAIN

/// SET_GAIN 应答：切换后的档位，以及切换后的当前音量（兼容“每档各记一个音量”）。
@immutable
class GainResult {
  const GainResult({required this.gain, required this.volume});

  final GainLevel gain;
  final int volume;

  static GainResult decode(List<int> data) {
    _expectLength(data, 2, 'SET_GAIN');
    return GainResult(gain: GainCodec.decode(data[0]), volume: _volume(data[1]));
  }

  List<int> encode() => [GainCodec.encode(gain), volume];

  @override
  bool operator ==(Object other) =>
      other is GainResult && other.gain == gain && other.volume == volume;

  @override
  int get hashCode => Object.hash(gain, volume);

  @override
  String toString() => 'GainResult(${gain.label}, volume: $volume)';
}

// ---------------------------------------------------------------- 5.5 / 5.6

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

/// 设备主动上报的内容（第 6 节）。
sealed class DeviceNotification {
  const DeviceNotification();

  /// 解码一帧上报；[cmd] 不是上报指令码时返回 null。
  static DeviceNotification? decode(int cmd, List<int> data) => switch (cmd) {
        Cmd.notifyState => StateChanged.decode(data),
        Cmd.notifyBattery => BatteryChanged.decode(data),
        _ => null,
      };
}

/// 6.1 NOTIFY_STATE：设备端按键改变了增益、音量或静音。
class StateChanged extends DeviceNotification {
  const StateChanged(this.state);

  final DeviceState state;

  static StateChanged decode(List<int> data) {
    _expectLength(data, 3, 'NOTIFY_STATE');
    return StateChanged(DeviceState(
      gain: GainCodec.decode(data[0]),
      volume: _volume(data[1]),
      isMuted: _flag(data[2], 'mute'),
    ));
  }

  static List<int> encode(DeviceState s) =>
      [GainCodec.encode(s.gain), s.volume, s.isMuted ? 1 : 0];

  @override
  String toString() => 'StateChanged($state)';
}

/// 6.2 NOTIFY_BATTERY：电量或充电状态变化。
class BatteryChanged extends DeviceNotification {
  const BatteryChanged({this.battery, this.isCharging});

  final int? battery;
  final bool? isCharging;

  static BatteryChanged decode(List<int> data) {
    _expectLength(data, 2, 'NOTIFY_BATTERY');
    return BatteryChanged(
      battery: _battery(data[0]),
      isCharging: _charging(data[1]),
    );
  }

  @override
  String toString() => 'BatteryChanged($battery%, charging: $isCharging)';
}

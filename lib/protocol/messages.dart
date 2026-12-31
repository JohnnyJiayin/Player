import 'package:flutter/foundation.dart';

import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/work_mode.dart';
import 'protocol_constants.dart';

/// 各条指令的数据部分（协议第 5、6 节，硬件方 2026-12-17 版）和 App 模型之间的转换。
///
/// 解码失败（长度不对、取值不在定义里）一律抛 [FormatException]。

// ---------------------------------------------------------------- 共用取值

/// 增益 gain 编码：00 = L，01 = M，02 = H。只有这 3 个值；LO 是独立的 lo_mode 字段（第 5 节）。
/// 显式映射，不依赖 [Gain] 的声明顺序。
abstract final class GainCodec {
  static int encode(Gain gain) => switch (gain) {
        Gain.low => 0x00,
        Gain.mid => 0x01,
        Gain.high => 0x02,
      };

  static Gain decode(int code) => switch (code) {
        0x00 => Gain.low,
        0x01 => Gain.mid,
        0x02 => Gain.high,
        _ => throw FormatException('未知的增益编码', code),
      };

  /// SET_GAIN 应答去掉状态码之后：1 字节，切换后的实际档位（5.3）。
  /// 增益和音量互相独立，应答里没有音量（Q2）。
  static Gain decodeData(List<int> data) {
    _expectLength(data, 1, 'SET_GAIN');
    return decode(data[0]);
  }
}

/// 工作模式 work_mode 编码：00 = USB，01 = 蓝牙（第 5 节）。
/// 显式映射，不依赖 [WorkMode] 的声明顺序。
abstract final class WorkModeCodec {
  static int encode(WorkMode mode) => switch (mode) {
        WorkMode.usb => 0x00,
        WorkMode.bluetooth => 0x01,
      };

  static WorkMode decode(int code) => switch (code) {
        0x00 => WorkMode.usb,
        0x01 => WorkMode.bluetooth,
        _ => throw FormatException('未知的工作模式编码', code),
      };

  /// SET_WORK_MODE 应答去掉状态码之后：1 字节，切换后的实际工作模式（5.7）。
  static WorkMode decodeData(List<int> data) {
    _expectLength(data, 1, 'SET_WORK_MODE');
    return decode(data[0]);
  }
}

/// LO 模式 lo_mode 编码：00 = 增益模式，01 = LO 模式（第 5 节）。true 表示 LO 模式。
abstract final class LoModeCodec {
  static int encode(bool isLineOut) => isLineOut ? 0x01 : 0x00;

  static bool decode(int code) => _flag(code, 'lo_mode');

  /// SET_LO_MODE 应答去掉状态码之后：1 字节，切换后的实际模式（5.8）。
  static bool decodeData(List<int> data) {
    _expectLength(data, 1, 'SET_LO_MODE');
    return decode(data[0]);
  }
}

/// 数字滤波器 filter 编码：00–05，按 AK4493S 手册 Table 25 从上到下的顺序（第 5 节）。
/// 显式映射，不依赖 [DigitalFilter] 的声明顺序。
abstract final class FilterCodec {
  static int encode(DigitalFilter filter) => switch (filter) {
        DigitalFilter.sharpRollOff => 0x00,
        DigitalFilter.slowRollOff => 0x01,
        DigitalFilter.shortDelaySharpRollOff => 0x02,
        DigitalFilter.shortDelaySlowRollOff => 0x03,
        DigitalFilter.superSlowRollOff => 0x04,
        DigitalFilter.lowDispersionShortDelay => 0x05,
      };

  static DigitalFilter decode(int code) => switch (code) {
        0x00 => DigitalFilter.sharpRollOff,
        0x01 => DigitalFilter.slowRollOff,
        0x02 => DigitalFilter.shortDelaySharpRollOff,
        0x03 => DigitalFilter.shortDelaySlowRollOff,
        0x04 => DigitalFilter.superSlowRollOff,
        0x05 => DigitalFilter.lowDispersionShortDelay,
        _ => throw FormatException('未知的滤波器编码', code),
      };

  /// SET_FILTER 应答去掉状态码之后：1 字节，切换后的实际滤波器（5.10）。
  static DigitalFilter decodeData(List<int> data) {
    _expectLength(data, 1, 'SET_FILTER');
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

/// GET_DEVICE_INFO 应答的内容：协议版本、型号、工作模式（5.1）。
/// 应答里没有固件版本号（2026-12-06 和硬件方确认）。
@immutable
class DeviceInfo {
  const DeviceInfo({
    required this.protocolVersion,
    required this.modelCode,
    required this.workMode,
  });

  /// 设备支持的协议版本。硬件每新增功能，协议版本号加 1，
  /// 设备支持哪些功能按这个版本号判断（第 1 节）。
  final int protocolVersion;

  /// 原始型号编码；不是我方型号时 [model] 为 null。
  final int modelCode;

  /// 设备当前的工作模式 USB / 蓝牙。
  final WorkMode workMode;

  DeviceModel? get model => DeviceModel.fromCode(modelCode);

  /// 应答数据去掉状态码之后的 3 字节：protocol, model, work_mode（5.1）。
  static DeviceInfo decode(List<int> data) {
    _expectLength(data, 3, 'GET_DEVICE_INFO');
    return DeviceInfo(
      protocolVersion: data[0],
      modelCode: data[1],
      workMode: WorkModeCodec.decode(data[2]),
    );
  }

  List<int> encode() => [protocolVersion, modelCode, WorkModeCodec.encode(workMode)];

  @override
  bool operator ==(Object other) =>
      other is DeviceInfo &&
      other.protocolVersion == protocolVersion &&
      other.modelCode == modelCode &&
      other.workMode == workMode;

  @override
  int get hashCode => Object.hash(protocolVersion, modelCode, workMode);

  @override
  String toString() =>
      'DeviceInfo(protocol: $protocolVersion, model: ${model?.displayName ?? modelCode}, workMode: ${workMode.name})';
}

// ---------------------------------------------------------------- 5.2 GET_STATE

/// 协议里的设备状态。
///
/// GET_STATE 应答去掉状态码之后（5.2）和 NOTIFY_STATE 上报（6.1）是同样的 9 个字节：
/// gain、volume、mute、work_mode、lo_mode、EQ（2 字节）、filter、low_battery。
///
/// EQ 的 2 字节只是占位：硬件方先固定填 `00 00`，以后再填实际数据（2026-12-17）。
/// 按 EQ 编码 `00 00` 是“31Hz -12dB”，不能当真，所以这里不解析也不检验，EQ 曲线仍由 App 保存。
/// 界面用的是 0–100 的 `DeviceState`，由 Service 用 `volume_scale.dart` 换算，这里不转。
@immutable
class DeviceStatus {
  const DeviceStatus({
    required this.gain,
    required this.volume,
    required this.isMuted,
    this.workMode = WorkMode.usb,
    this.isLineOut = false,
    this.filter = DigitalFilter.shortDelaySharpRollOff,
    this.isLowBattery = false,
  });

  /// 数据长度：9 字节（GET_STATE 应答另有 1 字节状态码在前面）。
  static const length = 9;

  /// EQ 占位的 2 字节（见类注释）。
  static const _eqPlaceholder = [0x00, 0x00];

  /// 增益 L / M / H。LO 模式下设备填什么还没定（协议第 9 节）。
  final Gain gain;

  /// 硬件音量 0–64。
  final int volume;
  final bool isMuted;
  final WorkMode workMode;

  /// lo_mode = 01。
  final bool isLineOut;

  /// 数字滤波器。
  final DigitalFilter filter;

  /// low_battery = 01。
  final bool isLowBattery;

  DeviceStatus copyWith({
    Gain? gain,
    int? volume,
    bool? isMuted,
    WorkMode? workMode,
    bool? isLineOut,
    DigitalFilter? filter,
    bool? isLowBattery,
  }) {
    return DeviceStatus(
      gain: gain ?? this.gain,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      workMode: workMode ?? this.workMode,
      isLineOut: isLineOut ?? this.isLineOut,
      filter: filter ?? this.filter,
      isLowBattery: isLowBattery ?? this.isLowBattery,
    );
  }

  static DeviceStatus decode(List<int> data) {
    _expectLength(data, length, 'GET_STATE / NOTIFY_STATE');
    return DeviceStatus(
      gain: GainCodec.decode(data[0]),
      volume: _volume(data[1]),
      isMuted: _flag(data[2], 'mute'),
      workMode: WorkModeCodec.decode(data[3]),
      isLineOut: LoModeCodec.decode(data[4]),
      // data[5]、data[6] 是 EQ 占位，不解析。
      filter: FilterCodec.decode(data[7]),
      isLowBattery: _flag(data[8], 'low_battery'),
    );
  }

  List<int> encode() => [
        GainCodec.encode(gain),
        volume,
        isMuted ? 1 : 0,
        WorkModeCodec.encode(workMode),
        LoModeCodec.encode(isLineOut),
        ..._eqPlaceholder,
        FilterCodec.encode(filter),
        isLowBattery ? 1 : 0,
      ];

  @override
  bool operator ==(Object other) =>
      other is DeviceStatus &&
      other.gain == gain &&
      other.volume == volume &&
      other.isMuted == isMuted &&
      other.workMode == workMode &&
      other.isLineOut == isLineOut &&
      other.filter == filter &&
      other.isLowBattery == isLowBattery;

  @override
  int get hashCode =>
      Object.hash(gain, volume, isMuted, workMode, isLineOut, filter, isLowBattery);

  @override
  String toString() => 'DeviceStatus(gain: ${gain.label}, level: $volume, muted: $isMuted, '
      'work: ${workMode.name}, lo: $isLineOut, filter: ${filter.name}, lowBattery: $isLowBattery)';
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

// ---------------------------------------------------------------- 5.9 SET_EQ

/// EQ 的 2 字节“频点 + 增益”（SET_EQ 请求、SET_EQ 应答去掉状态码之后，格式一样）：
///
/// - 频点 xx：00–09，依次是 31、63、125、250、500、1K、2K、4K、8K、16K Hz。
/// - 增益 yy：00–18，对应 -12 dB–+12 dB，步进 1 dB，`0C` = 0 dB（25 档，2026-12-10 硬件方确认）。
abstract final class EqCodec {
  static const length = 2;

  /// 增益编码的最大值：+12 dB。
  static const maxGainCode = 0x18;

  /// 0 dB 的编码。
  static const zeroGainCode = 0x0C;

  static List<int> encodePoint(EqPoint point) => [
        _band(point.band),
        (EqSettings.snap(point.db) / EqSettings.stepDb).round() + zeroGainCode,
      ];

  static EqPoint decodePoint(List<int> data) {
    _expectLength(data, length, 'EQ');
    final code = data[1];
    if (code > maxGainCode) throw FormatException('EQ 增益编码超出 00–18', code);
    return EqPoint(_band(data[0]), (code - zeroGainCode) * EqSettings.stepDb);
  }

  static int _band(int band) {
    if (band < 0 || band >= EqSettings.bandCount) {
      throw FormatException('EQ 频点超出 00–09', band);
    }
    return band;
  }
}

// ---------------------------------------------------------------- 6 主动上报

/// 设备主动上报的内容（第 6 节）：目前只有 NOTIFY_STATE。
sealed class DeviceNotification {
  const DeviceNotification();

  /// 解码一帧上报；[cmd] 不是上报指令码时返回 null。
  static DeviceNotification? decode(int cmd, List<int> data) => switch (cmd) {
        Cmd.notifyState => StateChanged.decode(data),
        _ => null,
      };
}

/// 6.1 NOTIFY_STATE：设备上的按键改变了任一字段，或低电量状态变化。
class StateChanged extends DeviceNotification {
  const StateChanged(this.status);

  final DeviceStatus status;

  static StateChanged decode(List<int> data) => StateChanged(DeviceStatus.decode(data));

  @override
  String toString() => 'StateChanged($status)';
}

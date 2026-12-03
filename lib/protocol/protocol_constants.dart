/// 《播放器遥控 BLE 控制协议 v0.1（草案）》里的常量。
///
/// 改协议时先改文档，再改这里；两边的编号（第 N 节）保持一致。
abstract final class Protocol {
  /// 帧头 `A5 5A`（第 3 节）。
  static const header0 = 0xA5;
  static const header1 = 0x5A;

  /// App 实现的协议版本。
  static const version = 0x01;

  /// 单帧最长 20 字节 = 默认 MTU 23 − 3 字节 ATT 头（第 2 节）。
  static const maxFrameLength = 20;

  /// 帧头 2 + 版本 1 + 序号 1 + 指令码 1 + 长度 1 + CRC 1。
  static const frameOverhead = 7;

  /// 数据部分最长 13 字节。
  static const maxPayloadLength = maxFrameLength - frameOverhead;

  /// 应答指令码 = 请求指令码 + 0x80（第 4 节）。
  static const responseFlag = 0x80;

  /// 主动上报的序号固定为 00（第 3 节）。
  static const notifySeq = 0x00;

  /// App 发出请求后 2 秒没收到应答就当作失败（第 7.2 节）。
  static const responseTimeout = Duration(seconds: 2);

  /// 状态码 04（设备忙）时，200ms 后自动重发一次（第 7.1 节）。
  static const busyRetryDelay = Duration(milliseconds: 200);

  /// 音量取值 0–100（第 5 节）。
  static const maxVolume = 100;

  /// 实际起作用的最大音量：软件 96 级，DSP 换算到硬件 16 级（每 6 级对应硬件 1 级）。
  /// 97–100 照常下发、保存和回传，只用于显示，输出和 96 相同（Q4，2026-12-03 确认）。
  static const maxEffectiveVolume = 96;

  /// 硬件音量级数。
  static const hardwareVolumeLevels = 16;

  /// 序列号最长 12 字节（数据 13 字节 − 1 字节状态码）。
  static const maxSerialLength = maxPayloadLength - 1;
}

/// 指令码（第 4 节）。
abstract final class Cmd {
  static const getDeviceInfo = 0x01;
  static const getSerial = 0x02;
  static const getState = 0x03;
  static const setGain = 0x10;
  static const setVolume = 0x11;
  static const setMute = 0x12;
  static const notifyState = 0x40;
  static const notifyBattery = 0x41;

  /// 设备收到无法解析的帧时回的错误帧（第 7.1 节）。
  static const error = 0xFF;

  static int responseOf(int requestCmd) => requestCmd | Protocol.responseFlag;

  static bool isNotify(int cmd) => cmd == notifyState || cmd == notifyBattery;

  static String name(int cmd) => switch (cmd) {
        getDeviceInfo => 'GET_DEVICE_INFO',
        getSerial => 'GET_SERIAL',
        getState => 'GET_STATE',
        setGain => 'SET_GAIN',
        setVolume => 'SET_VOLUME',
        setMute => 'SET_MUTE',
        notifyState => 'NOTIFY_STATE',
        notifyBattery => 'NOTIFY_BATTERY',
        error => 'ERROR',
        _ when cmd & Protocol.responseFlag != 0 =>
          '${name(cmd & ~Protocol.responseFlag)}_ACK',
        _ => '0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()}',
      };
}

/// 应答状态码（第 7.1 节）。
enum ProtocolStatus {
  success(0x00),
  outOfRange(0x01),
  unsupportedCommand(0x02),
  checksumError(0x03),
  busy(0x04),
  unsupportedVersion(0x05),

  /// 文档里没有定义的状态码（新固件可能会加）。
  unknown(-1);

  const ProtocolStatus(this.code);

  final int code;

  static ProtocolStatus fromCode(int code) {
    for (final s in values) {
      if (s.code == code) return s;
    }
    return unknown;
  }
}

/// 型号编码（第 5 节“共用的取值定义”）。
enum DeviceModel {
  forms(0x01, 'Forms');

  const DeviceModel(this.code, this.displayName);

  final int code;
  final String displayName;

  /// 不是我方型号时返回 null。
  static DeviceModel? fromCode(int code) {
    for (final m in values) {
      if (m.code == code) return m;
    }
    return null;
  }
}

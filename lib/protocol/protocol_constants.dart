/// 《播放器遥控 BLE 控制协议 v0.1（草案）》（硬件方 2026-12-17 版）里的常量。
/// 相对上一版（2026-12-10）：加了 SET_FILTER（5.10）；GET_STATE / NOTIFY_STATE 的状态从 6 字节变成 9 字节，
/// 在 LO 和低电量之间插入 EQ（2 字节，暂时固定 `00 00`）和 filter（1 字节）。
/// 和硬件方的对照、待确认的地方见 `docs/protocol-eq.md`。
///
/// 改协议时先改文档，再改这里；两边的编号（第 N 节）保持一致。
abstract final class Protocol {
  /// 帧头 `A5 5A`（第 3 节）。
  static const header0 = 0xA5;
  static const header1 = 0x5A;

  /// App 实现的协议版本。硬件每新增功能，协议版本号加 1；
  /// 设备支持哪些功能按 GET_DEVICE_INFO 里的协议版本判断，不看固件版本（第 1 节）。
  static const version = 0x01;

  /// 单帧最长 20 字节 = 默认 MTU 23 − 3 字节 ATT 头（第 2 节）。
  static const maxFrameLength = 20;

  /// 帧尾 `AA 55`（第 3 节，2026-12-10 新加）。不参与 CRC。
  static const tail0 = 0xAA;
  static const tail1 = 0x55;

  /// 帧头 2 + 版本 1 + 序号 1 + 指令码 1 + 长度 1 + CRC 1 + 帧尾 2。
  static const frameOverhead = 9;

  /// 数据部分最长 11 字节。
  static const maxPayloadLength = maxFrameLength - frameOverhead;

  /// 应答指令码 = 请求指令码 + 0x80（第 4 节）。
  static const responseFlag = 0x80;

  /// 主动上报的序号固定为 00（第 3 节）。
  static const notifySeq = 0x00;

  /// App 发出请求后 2 秒没收到应答就当作失败（第 7.2 节）。
  static const responseTimeout = Duration(seconds: 2);

  /// 状态码 04（设备忙）时，200ms 后自动重发一次（第 7.1 节）。
  static const busyRetryDelay = Duration(milliseconds: 200);

  /// 透传 Service（第 2 节，2026-12-03 用 nRF Connect 确认）。
  ///
  /// FFE0 是很多蓝牙模块通用的 UUID，只凭它不能认定是我方设备：
  /// 先按蓝牙名称 [deviceName] 筛选，再用 GET_DEVICE_INFO 确认型号。
  static const serviceUuid = '0000FFE0-0000-1000-8000-00805F9B34FB';

  /// RX（模块接收）：App 写入，Write Without Response。
  static const rxUuid = '0000FFE2-0000-1000-8000-00805F9B34FB';

  /// TX（模块发送）：设备通知，Notify。
  static const txUuid = '0000FFE1-0000-1000-8000-00805F9B34FB';

  /// 我方设备的蓝牙名称，用于先按名称筛选（第 2 节、PRD D-01）。
  static const deviceName = 'FORMS';

  /// 音量取值 0–64（`00`–`40`），就是硬件内部音量；设备按键每次加减 4（第 5 节）。
  ///
  /// 界面 0–100 和它的换算见 `volume_scale.dart`。
  static const maxVolume = 64;
}

/// 指令码（第 4 节）。
abstract final class Cmd {
  static const getDeviceInfo = 0x01;
  static const getState = 0x03;

  static const setGain = 0x10;
  static const setVolume = 0x11;
  static const setMute = 0x12;

  /// SET_WORK_MODE（5.7）：切换工作模式 USB / 蓝牙。请求 1 字节 work_mode，应答 status + work_mode。
  /// 设备切换后会重启，App 不等应答（2026-12-15）。
  static const setWorkMode = 0x13;

  /// SET_LO_MODE（5.8）：切换增益模式 / LO 模式。请求 1 字节 lo_mode，应答 status + lo_mode。
  static const setLoMode = 0x14;

  /// SET_EQ（5.9）：设置一个频点的增益。请求 2 字节（频点、增益），应答 status + 频点 + 增益。
  static const setEq = 0x15;

  /// SET_FILTER（5.10）：切换数字滤波器。请求 1 字节 filter（00–05），应答 status + filter。
  static const setFilter = 0x16;

  static const notifyState = 0x40;

  /// 设备收到无法解析的帧时回的错误帧（第 7.1 节）。
  static const error = 0xFF;

  static int responseOf(int requestCmd) => requestCmd | Protocol.responseFlag;

  static bool isNotify(int cmd) => cmd == notifyState;

  static String name(int cmd) => switch (cmd) {
        getDeviceInfo => 'GET_DEVICE_INFO',
        getState => 'GET_STATE',
        setGain => 'SET_GAIN',
        setVolume => 'SET_VOLUME',
        setMute => 'SET_MUTE',
        setWorkMode => 'SET_WORK_MODE',
        setLoMode => 'SET_LO_MODE',
        setEq => 'SET_EQ',
        setFilter => 'SET_FILTER',
        notifyState => 'NOTIFY_STATE',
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

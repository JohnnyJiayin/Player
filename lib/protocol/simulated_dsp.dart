import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/work_mode.dart';
import 'frame.dart';
import 'messages.dart';
import 'protocol_constants.dart';
import 'protocol_transport.dart';

/// 按协议（硬件方 2026-12-17 版）行为模拟的设备端（蓝牙模块透传 + DSP），用来在新固件样机到之前开发和测试 App。
///
/// 它就是一条 [ProtocolTransport]：App 写进来的字节按 DSP 的方式切帧、执行、应答。
/// 按硬件方 2026-12-04、12-06 的答复：
/// - 增益 L/M/H（SET_GAIN）和 LO 模式（SET_LO_MODE）是两个字段。SET_GAIN 只改 gain，SET_LO_MODE 只改 lo_mode；
///   LO 模式下 gain 保留切到 LO 之前的档位（协议第 9 节的建议，还没确认）。
/// - 增益和音量互相独立，切换增益或 LO 不改变音量（Q2）。
/// - 音量 0–64，就是硬件内部音量；设备按键每次加减 4（协议 v0.3）。
/// - 工作模式 USB / 蓝牙（SET_WORK_MODE），切换不影响其他字段。切换后设备重启（2026-12-15）：
///   不回应答，蓝牙断开（[restarts] 发出一个事件，由模拟的蓝牙负责断开、过一会儿重新开机）。
/// - 只报是否低电量，没有电量百分比；低电量状态变化时上报 NOTIFY_STATE（[setLowBattery]）。
/// - 没有序列号（Q7），也没有固件版本号：GET_DEVICE_INFO 回协议版本、型号和当前工作模式（5.1）。
/// - EQ（5.9）：SET_EQ 每次设一个频点；设备记住 10 个频点的增益（[eq]）。
///   EQ 是纯 App 调节（2026-12-10）：设备上没有能改 EQ 的东西；
///   GET_STATE / NOTIFY_STATE 里 EQ 的 2 字节固定填 `00 00`（2026-12-17）。
///   不支持 EQ 的固件用 `unsupportedCommands: {Cmd.setEq}` 模拟。
/// - 数字滤波器（SET_FILTER，5.10）：6 种，切换不影响其他字段。
/// - 应答的序号填 00（2026-12-10：芯片是多核架构，带不回请求的序号），和上报一样；
///   `echoSeq: true` 模拟以后能带回序号的固件。
/// - 断电保存设置：[disconnect] 之后 [reconnect]，读到的还是原来的状态。
///
/// 另有一组测试钩子：模拟按键上报、指定状态码、丢应答（超时）、传输出错、断开和重连。
class SimulatedDsp implements ProtocolTransport {
  SimulatedDsp({
    DeviceStatus initial = const DeviceStatus(
      gain: Gain.mid,
      volume: 32,
      isMuted: false,
    ),
    this.modelCode = 0x01,
    this.protocolVersion = Protocol.version,
    int? reportedProtocolVersion,
    this.legacyFirmware = false,
    Set<int> unsupportedCommands = const {},
    this.responseDelay = const Duration(milliseconds: 10),
    EqSettings eq = EqSettings.flat,
    this.echoSeq = false,
    this.restartsOnWorkMode = true,
  })  : _status = initial,
        _eq = eq,
        reportedProtocolVersion = reportedProtocolVersion ?? protocolVersion,
        _unsupported = {...unsupportedCommands};

  final int modelCode;

  /// 设备接受的帧版本；收到其他版本的帧时回状态码 05。
  final int protocolVersion;

  /// GET_DEVICE_INFO 里报告的协议版本，默认和 [protocolVersion] 相同。
  /// 设成更大的值可以模拟“固件比 App 新，但仍兼容旧版本的帧”（第 8 节：提示更新 App）。
  final int reportedProtocolVersion;

  /// 旧固件：不认识协议，什么都不回（GET_DEVICE_INFO 超时 → App 断开，稍后重试）。
  final bool legacyFirmware;
  final Duration responseDelay;

  /// 应答带回请求的序号（协议原来的规定）。默认 false：和现在的固件一样，应答序号填 00。
  final bool echoSeq;

  /// 切换工作模式后重启、蓝牙断开（默认）。false：切完照常回应答，蓝牙不断（模拟只有 DSP 重启的设备）。
  final bool restartsOnWorkMode;

  int _replySeq(int requestSeq) => echoSeq ? requestSeq : Protocol.notifySeq;

  final Set<int> _unsupported;

  /// 设备的全部状态。
  DeviceStatus _status;

  /// 设备上 10 个频点的增益。
  EqSettings _eq;

  /// 最近一次设置的频点和增益：SET_EQ 失败时应答里带它（5.9，具体填什么待硬件确认）。
  EqPoint _lastEq = const EqPoint(0, 0);

  final _decoder = FrameDecoder();
  StreamController<Uint8List> _incoming = StreamController<Uint8List>.broadcast();
  final Set<Timer> _timers = {};
  final Queue<ProtocolStatus> _injected = Queue();
  int _repliesToDrop = 0;
  bool _corruptNextRequest = false;
  bool _corruptNextReply = false;
  bool _connected = true;
  final _restarts = StreamController<void>.broadcast();

  /// DSP 正确收到的帧（不含坏帧），按收到顺序。
  final List<Frame> received = [];

  /// DSP 收到的坏帧数。
  int corruptedCount = 0;

  DeviceStatus get status => _status;

  EqSettings get eq => _eq;

  bool get isConnected => _connected;

  /// 设备重启（切换工作模式之后）。`SimulatedBleCentral` 听它断开连接、过一会儿重新开机。
  Stream<void> get restarts => _restarts.stream;

  /// 当前这次连接的数据。[reconnect] 之后是一条新的流，要重新订阅。
  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    if (!_connected) throw StateError('设备已断开');
    final data = Uint8List.fromList(bytes);
    if (_corruptNextRequest) {
      _corruptNextRequest = false;
      data[data.length - 3] ^= 0xFF; // CRC（后面是 2 字节帧尾）
    }
    for (final event in _decoder.add(data)) {
      switch (event) {
        case DecodedFrame(:final frame):
          received.add(frame);
          if (!legacyFirmware) _later(() => _handle(frame));
        case CorruptedFrame(:final seq):
          corruptedCount++;
          if (!legacyFirmware) {
            _later(() => _send(Frame(
                seq: _replySeq(seq),
                cmd: Cmd.error,
                payload: [ProtocolStatus.checksumError.code])));
          }
      }
    }
  }

  // ---------------------------------------------------------- 测试钩子

  /// 模拟设备上的物理按键：改变状态并主动上报 NOTIFY_STATE（第 6.1 节）。
  void pressButtons({
    Gain? gain,
    bool? lineOut,
    int? volume,
    bool? muted,
    WorkMode? workMode,
    DigitalFilter? filter,
  }) {
    if (volume != null) RangeError.checkValueInInterval(volume, 0, Protocol.maxVolume, 'volume');
    _status = _status.copyWith(
        gain: gain,
        isLineOut: lineOut,
        volume: volume,
        isMuted: muted,
        workMode: workMode,
        filter: filter);
    _notify();
  }

  /// 主动上报 NOTIFY_STATE，9 字节（6.1）。
  void _notify() => _send(Frame(
      seq: Protocol.notifySeq,
      cmd: Cmd.notifyState,
      payload: _status.encode()));

  /// 模拟设备上的增益键：L → M → H → L 循环，不改 LO 模式，并上报 NOTIFY_STATE。
  void pressGainKey() =>
      pressButtons(gain: Gain.values[(_status.gain.index + 1) % Gain.values.length]);

  /// 模拟设备上开关 LO：gain 保留原来的档位，并上报 NOTIFY_STATE。
  void pressLoKey() => pressButtons(lineOut: !_status.isLineOut);

  /// 模拟电量变化：低电量状态变了才上报 NOTIFY_STATE，同一状态不重复上报（6.1）。
  void setLowBattery(bool low) {
    if (_status.isLowBattery == low) return;
    _status = _status.copyWith(isLowBattery: low);
    _notify();
  }

  /// 模拟设备上的音量键：每按一次加减 [volumeKeyStep]（4），到 0 / 64 为止，并上报 NOTIFY_STATE。
  void pressVolumeKey({required bool up}) {
    final next = _status.volume + (up ? volumeKeyStep : -volumeKeyStep);
    pressButtons(volume: next.clamp(0, Protocol.maxVolume));
  }

  /// 设备音量键每次改变的硬件音量。
  static const volumeKeyStep = 4;

  /// 模拟在设备上切换工作模式 USB / 蓝牙：改变状态并上报 NOTIFY_STATE。
  void switchWorkMode(WorkMode mode) => pressButtons(workMode: mode);

  /// 接下来 [times] 条请求不执行，直接回 [status]（如设备忙）。
  /// 回 [ProtocolStatus.checksumError] 时按第 7.1 节发 ERROR 帧。
  void injectStatus(ProtocolStatus status, {int times = 1}) {
    for (var i = 0; i < times; i++) {
      _injected.add(status);
    }
  }

  /// 接下来 [times] 条请求照常执行，但应答在路上丢了：App 那边会超时（第 7.2 节）。
  void dropReplies({int times = 1}) => _repliesToDrop += times;

  /// 下一条 App → 设备的帧在传输中损坏（CRC 对不上）。
  void corruptNextRequest() => _corruptNextRequest = true;

  /// 下一条设备 → App 的帧在传输中损坏。
  void corruptNextReply() => _corruptNextReply = true;

  /// 模拟蓝牙断开：之后写入抛异常，[incoming] 结束，还没发出的应答丢掉。设备状态保留。
  Future<void> disconnect() async {
    if (!_connected) return;
    _connected = false;
    _cancelTimers();
    _decoder.reset();
    await _incoming.close();
  }

  /// 模拟重新连上：[incoming] 换成一条新的流，状态还是断开前的（断电保存）。
  ///
  /// 按第 8 节，App 要重新订阅 [incoming]、新建 `ProtocolClient`，从握手重新开始。
  void reconnect() {
    if (_connected) return;
    _incoming = StreamController<Uint8List>.broadcast();
    _connected = true;
  }

  void dispose() {
    _cancelTimers();
    if (!_incoming.isClosed) _incoming.close();
    if (!_restarts.isClosed) _restarts.close();
  }

  // ---------------------------------------------------------- DSP 逻辑

  void _handle(Frame req) {
    Frame reply(List<int> payload) =>
        Frame(seq: _replySeq(req.seq), cmd: Cmd.responseOf(req.cmd), payload: payload);

    if (req.version != protocolVersion) {
      _send(reply([ProtocolStatus.unsupportedVersion.code]));
      return;
    }
    if (_unsupported.contains(req.cmd) || !_known(req.cmd)) {
      _send(reply([ProtocolStatus.unsupportedCommand.code]));
      return;
    }
    if (_injected.isNotEmpty) {
      final s = _injected.removeFirst();
      if (s == ProtocolStatus.checksumError) {
        _send(Frame(seq: _replySeq(req.seq), cmd: Cmd.error, payload: [s.code]));
      } else {
        // 状态码不是 00 时，后面仍然填设备当前的真实值（第 5 节）。
        _send(reply([s.code, ..._currentValues(req.cmd)]));
      }
      return;
    }

    final p = req.payload;
    final outOfRange = ProtocolStatus.outOfRange.code;
    switch (req.cmd) {
      case Cmd.setGain:
        if (p.length != 1 || p[0] > 0x02) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 增益和音量互相独立，也不碰 LO 模式：只改 gain（5.3）。
        _status = _status.copyWith(gain: GainCodec.decode(p[0]));
      case Cmd.setVolume:
        if (p.length != 1 || p[0] > Protocol.maxVolume) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        _status = _status.copyWith(volume: p[0]);
      case Cmd.setMute:
        if (p.length != 1 || p[0] > 1) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 静音和音量各自独立：不改变音量值（5.5）。
        _status = _status.copyWith(isMuted: p[0] == 1);
      case Cmd.setWorkMode:
        if (p.length != 1 || p[0] > 0x01) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 只切工作模式，其他状态不动（5.7）；切完设备重启，不回应答，蓝牙断开（2026-12-15）。
        // 设置断电保存，重连后读到的是新的工作模式。
        _status = _status.copyWith(workMode: WorkModeCodec.decode(p[0]));
        if (restartsOnWorkMode) {
          unawaited(disconnect());
          if (!_restarts.isClosed) _restarts.add(null);
          return;
        }
      case Cmd.setLoMode:
        if (p.length != 1 || p[0] > 0x01) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 只切 LO 模式，gain 保留原来的档位（5.8）。
        _status = _status.copyWith(isLineOut: LoModeCodec.decode(p[0]));
      case Cmd.setEq:
        final EqPoint point;
        try {
          point = EqCodec.decodePoint(p);
        } on FormatException {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 只改这一个频点，不影响其他字段（5.9）。
        _eq = _eq.withPoint(point);
        _lastEq = point;
      case Cmd.setFilter:
        if (p.length != 1 || p[0] > 0x05) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 只切滤波器，其他状态不动（5.10）。
        _status = _status.copyWith(filter: FilterCodec.decode(p[0]));
    }
    _send(reply([ProtocolStatus.success.code, ..._currentValues(req.cmd)]));
  }

  bool _known(int cmd) => const {
        Cmd.getDeviceInfo,
        Cmd.getState,
        Cmd.setGain,
        Cmd.setVolume,
        Cmd.setMute,
        Cmd.setWorkMode,
        Cmd.setLoMode,
        Cmd.setEq,
        Cmd.setFilter,
      }.contains(cmd);

  /// 应答里状态码后面的字段（第 5 节）。
  List<int> _currentValues(int cmd) => switch (cmd) {
        Cmd.getDeviceInfo => [reportedProtocolVersion, modelCode, WorkModeCodec.encode(_status.workMode)],
        Cmd.getState => _status.encode(),
        Cmd.setGain => [GainCodec.encode(_status.gain)],
        Cmd.setVolume => [_status.volume],
        Cmd.setMute => [_status.isMuted ? 1 : 0],
        Cmd.setWorkMode => [WorkModeCodec.encode(_status.workMode)],
        Cmd.setLoMode => [LoModeCodec.encode(_status.isLineOut)],
        Cmd.setEq => EqCodec.encodePoint(_lastEq),
        Cmd.setFilter => [FilterCodec.encode(_status.filter)],
        _ => const [],
      };

  void _send(Frame frame) {
    if (!_connected || _incoming.isClosed) return;
    if (!Cmd.isNotify(frame.cmd) && _repliesToDrop > 0) { // 只丢应答，不丢上报
      _repliesToDrop--;
      return;
    }
    final bytes = frame.encode();
    if (_corruptNextReply) {
      _corruptNextReply = false;
      bytes[bytes.length - 3] ^= 0xFF; // CRC（后面是 2 字节帧尾）
    }
    _incoming.add(bytes);
  }

  void _later(void Function() action) {
    late final Timer timer;
    timer = Timer(responseDelay, () {
      _timers.remove(timer);
      if (_connected) action();
    });
    _timers.add(timer);
  }

  void _cancelTimers() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }
}

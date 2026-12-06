import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../models/output_mode.dart';
import '../models/output_target.dart';
import 'frame.dart';
import 'messages.dart';
import 'protocol_constants.dart';
import 'protocol_transport.dart';

/// 按协议 v0.2 行为模拟的设备端（蓝牙模块透传 + DSP），用来在新固件样机到之前开发和测试 App。
///
/// 它就是一条 [ProtocolTransport]：App 写进来的字节按 DSP 的方式切帧、执行、应答。
/// 按硬件方 2026-12-04 的答复：
/// - 输出模式：增益 L/M/H 或 LO，二选一（Q3）。
/// - 增益和音量互相独立，切换输出模式不改变音量（Q2）。
/// - 音量 0–64，就是硬件内部音量；设备按键每次加减 4（协议 v0.3）。
/// - 没有电量、没有序列号（Q5、Q7）。
/// - 输出方式 USB / 蓝牙：和其他控制互相独立，切换不影响增益、音量、静音（2026-12-06 确认）；
///   SET_OUTPUT 切换，GET_STATE / NOTIFY_STATE 第 4 个字节报当前值（[reportsOutputTarget] 为 false 时模拟旧固件，只报 3 个字节）。
/// - 断电保存设置：[disconnect] 之后 [reconnect]，读到的还是原来的状态。
///
/// 另有一组测试钩子：模拟按键上报、指定状态码、丢应答（超时）、传输出错、断开和重连。
class SimulatedDsp implements ProtocolTransport {
  SimulatedDsp({
    DeviceStatus initial = const DeviceStatus(
      outputMode: OutputMode.mid,
      volume: 32,
      isMuted: false,
    ),
    this.modelCode = 0x01,
    this.firmware = const FirmwareVersion(1, 0, 0),
    this.protocolVersion = Protocol.version,
    int? reportedProtocolVersion,
    this.legacyFirmware = false,
    Set<int> unsupportedCommands = const {},
    this.responseDelay = const Duration(milliseconds: 10),
    OutputTarget outputTarget = OutputTarget.usb,
    this.reportsOutputTarget = true,
  })  : _status = initial.copyWith(outputTarget: initial.outputTarget ?? outputTarget),
        reportedProtocolVersion = reportedProtocolVersion ?? protocolVersion,
        _unsupported = {...unsupportedCommands};

  final int modelCode;
  final FirmwareVersion firmware;

  /// 设备接受的帧版本；收到其他版本的帧时回状态码 05。
  final int protocolVersion;

  /// GET_DEVICE_INFO 里报告的协议版本，默认和 [protocolVersion] 相同。
  /// 设成更大的值可以模拟“固件比 App 新，但仍兼容旧版本的帧”（第 8 节：提示更新 App）。
  final int reportedProtocolVersion;

  /// 旧固件：不认识协议，什么都不回（第 8 节：GET_DEVICE_INFO 超时 → 需要升级固件）。
  final bool legacyFirmware;
  final Duration responseDelay;

  /// GET_STATE / NOTIFY_STATE 带上第 4 个字节（输出方式）。false 模拟还没加这个字段的旧固件。
  final bool reportsOutputTarget;

  final Set<int> _unsupported;

  /// 设备的全部状态，[DeviceStatus.outputTarget] 始终有值。
  DeviceStatus _status;

  final _decoder = FrameDecoder();
  StreamController<Uint8List> _incoming = StreamController<Uint8List>.broadcast();
  final Set<Timer> _timers = {};
  final Queue<ProtocolStatus> _injected = Queue();
  int _repliesToDrop = 0;
  bool _corruptNextRequest = false;
  bool _corruptNextReply = false;
  bool _connected = true;

  /// DSP 正确收到的帧（不含坏帧），按收到顺序。
  final List<Frame> received = [];

  /// DSP 收到的坏帧数。
  int corruptedCount = 0;

  DeviceStatus get status => _status;

  OutputTarget get outputTarget => _status.outputTarget!;

  bool get isConnected => _connected;

  /// 当前这次连接的数据。[reconnect] 之后是一条新的流，要重新订阅。
  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    if (!_connected) throw StateError('设备已断开');
    final data = Uint8List.fromList(bytes);
    if (_corruptNextRequest) {
      _corruptNextRequest = false;
      data[data.length - 1] ^= 0xFF;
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
                seq: seq,
                cmd: Cmd.error,
                payload: [ProtocolStatus.checksumError.code])));
          }
      }
    }
  }

  // ---------------------------------------------------------- 测试钩子

  /// 模拟设备上的物理按键：改变状态并主动上报 NOTIFY_STATE（第 6.1 节）。
  void pressButtons({
    OutputMode? outputMode,
    int? volume,
    bool? muted,
    OutputTarget? outputTarget,
  }) {
    if (volume != null) RangeError.checkValueInInterval(volume, 0, Protocol.maxVolume, 'volume');
    _status = _status.copyWith(
        outputMode: outputMode, volume: volume, isMuted: muted, outputTarget: outputTarget);
    _send(Frame(
        seq: Protocol.notifySeq,
        cmd: Cmd.notifyState,
        payload: _encodeStatus()));
  }

  /// GET_STATE / NOTIFY_STATE 的数据：新固件 4 字节，旧固件 3 字节。
  List<int> _encodeStatus() {
    final bytes = _status.encode();
    return reportsOutputTarget ? bytes : bytes.sublist(0, 3);
  }

  /// 模拟设备上的音量键：每按一次加减 [volumeKeyStep]（4），到 0 / 64 为止，并上报 NOTIFY_STATE。
  void pressVolumeKey({required bool up}) {
    final next = _status.volume + (up ? volumeKeyStep : -volumeKeyStep);
    pressButtons(volume: next.clamp(0, Protocol.maxVolume));
  }

  /// 设备音量键每次改变的硬件音量。
  static const volumeKeyStep = 4;

  /// 模拟在设备上切换输出方式 USB / 蓝牙：改变状态并上报 NOTIFY_STATE。
  void switchOutput(OutputTarget target) => pressButtons(outputTarget: target);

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
  }

  // ---------------------------------------------------------- DSP 逻辑

  void _handle(Frame req) {
    Frame reply(List<int> payload) =>
        Frame(seq: req.seq, cmd: Cmd.responseOf(req.cmd), payload: payload);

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
        _send(Frame(seq: req.seq, cmd: Cmd.error, payload: [s.code]));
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
        if (p.length != 1 || p[0] > 0x03) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 增益和音量互相独立：只改输出模式（5.3）。
        _status = _status.copyWith(outputMode: OutputModeCodec.decode(p[0]));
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
      case Cmd.setOutput:
        if (p.length != 1 || p[0] > 0x01) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        // 只切输出方式，其他状态不动。
        _status = _status.copyWith(outputTarget: OutputTargetCodec.decode(p[0]));
    }
    _send(reply([ProtocolStatus.success.code, ..._currentValues(req.cmd)]));
  }

  bool _known(int cmd) => const {
        Cmd.getDeviceInfo,
        Cmd.getState,
        Cmd.setGain,
        Cmd.setVolume,
        Cmd.setMute,
        Cmd.setOutput,
      }.contains(cmd);

  /// 应答里状态码后面的字段（第 5 节）。
  List<int> _currentValues(int cmd) => switch (cmd) {
        Cmd.getDeviceInfo => [
            reportedProtocolVersion,
            modelCode,
            firmware.major,
            firmware.minor,
            firmware.patch,
          ],
        Cmd.getState => _encodeStatus(),
        Cmd.setGain => [OutputModeCodec.encode(_status.outputMode)],
        Cmd.setVolume => [_status.volume],
        Cmd.setMute => [_status.isMuted ? 1 : 0],
        Cmd.setOutput => [OutputTargetCodec.encode(outputTarget)],
        _ => const [],
      };

  void _send(Frame frame) {
    if (!_connected || _incoming.isClosed) return;
    if (frame.seq != Protocol.notifySeq && _repliesToDrop > 0) {
      _repliesToDrop--;
      return;
    }
    final bytes = frame.encode();
    if (_corruptNextReply) {
      _corruptNextReply = false;
      bytes[bytes.length - 1] ^= 0xFF;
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

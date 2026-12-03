import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../models/gain_level.dart';
import 'frame.dart';
import 'messages.dart';
import 'protocol_constants.dart';
import 'protocol_transport.dart';

/// 按协议 v0.1 行为模拟的设备端（蓝牙模块透传 + DSP），用来在新固件样机到之前开发和测试 App。
///
/// 它就是一条 [ProtocolTransport]：App 写进来的字节按 DSP 的方式切帧、执行、应答。
/// 已和硬件方确认的行为（2026-12-03）：
/// - 每个增益档位各自记一个音量（Q2）：切档后音量变成该档上次的音量。
/// - 音量 0–100 原样保存、原样回传；实际输出只到 96，97–100 和 96 一样（Q4），见 [effectiveVolume]。
///
/// 另有一组测试钩子：模拟按键上报、电量上报、设备忙、传输出错、断开。
class SimulatedDsp implements ProtocolTransport {
  SimulatedDsp({
    DeviceStatus initial = const DeviceStatus(
      gain: GainLevel.mid,
      volume: 50,
      isMuted: false,
      battery: 85,
      isCharging: false,
    ),
    this.serial = 'BTP24050012',
    this.modelCode = 0x01,
    this.firmware = const FirmwareVersion(1, 0, 0),
    this.protocolVersion = Protocol.version,
    this.legacyFirmware = false,
    this.volumePerGain = true,
    Set<int> unsupportedCommands = const {},
    this.responseDelay = const Duration(milliseconds: 10),
  })  : _status = initial,
        _unsupported = {...unsupportedCommands} {
    if (volumePerGain) {
      for (final g in GainLevel.values) {
        _volumeByGain[g] = initial.volume;
      }
    }
  }

  final String serial;
  final int modelCode;
  final FirmwareVersion firmware;

  /// 设备支持的协议版本，GET_DEVICE_INFO 里返回；收到其他版本的帧时回状态码 05。
  final int protocolVersion;

  /// 旧固件：不认识协议，什么都不回（第 8 节：GET_DEVICE_INFO 超时 → 需要升级固件）。
  final bool legacyFirmware;

  /// 每档各记一个音量。已确认为 true；设成 false 只用于对比测试。
  final bool volumePerGain;
  final Duration responseDelay;

  final Set<int> _unsupported;
  DeviceStatus _status;
  final Map<GainLevel, int> _volumeByGain = {};

  final _decoder = FrameDecoder();
  final _incoming = StreamController<Uint8List>.broadcast();
  final Set<Timer> _timers = {};
  final Queue<ProtocolStatus> _injected = Queue();
  bool _corruptNextRequest = false;
  bool _corruptNextReply = false;
  bool _connected = true;

  /// DSP 正确收到的帧（不含坏帧），按收到顺序。
  final List<Frame> received = [];

  /// DSP 收到的坏帧数。
  int corruptedCount = 0;

  DeviceStatus get status => _status;

  /// 当前实际输出的音量：超过 [Protocol.maxEffectiveVolume] 的部分没有效果。
  int get effectiveVolume => _status.volume > Protocol.maxEffectiveVolume
      ? Protocol.maxEffectiveVolume
      : _status.volume;

  bool get isConnected => _connected;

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
  void pressButtons({GainLevel? gain, int? volume, bool? muted}) {
    if (gain != null) _switchGain(gain);
    if (volume != null) _status = _status.copyWith(volume: volume);
    if (muted != null) _status = _status.copyWith(isMuted: muted);
    _rememberVolume();
    final s = _status.toDeviceState();
    _send(Frame(
        seq: Protocol.notifySeq,
        cmd: Cmd.notifyState,
        payload: StateChanged.encode(s)));
  }

  /// 模拟电量或充电状态变化，主动上报 NOTIFY_BATTERY（第 6.2 节）。
  void reportBattery(int? battery, {bool? charging}) {
    _status = DeviceStatus(
      gain: _status.gain,
      volume: _status.volume,
      isMuted: _status.isMuted,
      battery: battery,
      isCharging: charging,
    );
    _send(Frame(
      seq: Protocol.notifySeq,
      cmd: Cmd.notifyBattery,
      payload: [battery ?? 0xFF, switch (charging) { null => 0xFF, true => 1, false => 0 }],
    ));
  }

  /// 接下来 [times] 条请求不执行，直接回 [status]（如设备忙）。
  /// 回 [ProtocolStatus.checksumError] 时按第 7.1 节发 ERROR 帧。
  void injectStatus(ProtocolStatus status, {int times = 1}) {
    for (var i = 0; i < times; i++) {
      _injected.add(status);
    }
  }

  /// 下一条 App → 设备的帧在传输中损坏（CRC 对不上）。
  void corruptNextRequest() => _corruptNextRequest = true;

  /// 下一条设备 → App 的帧在传输中损坏。
  void corruptNextReply() => _corruptNextReply = true;

  /// 模拟蓝牙断开：之后写入抛异常，[incoming] 结束。
  Future<void> disconnect() async {
    if (!_connected) return;
    _connected = false;
    dispose();
  }

  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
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
    const ok = 0x00;
    final outOfRange = ProtocolStatus.outOfRange.code;
    switch (req.cmd) {
      case Cmd.getDeviceInfo:
        _send(reply([
          ok,
          protocolVersion,
          modelCode,
          firmware.major,
          firmware.minor,
          firmware.patch,
        ]));
      case Cmd.getSerial:
        _send(reply([ok, ...serial.codeUnits]));
      case Cmd.getState:
        _send(reply([ok, ..._status.encode()]));
      case Cmd.setGain:
        if (p.length != 1 || p[0] > 0x03) {
          _send(reply([outOfRange, ..._currentValues(req.cmd)]));
          return;
        }
        _switchGain(GainCodec.decode(p[0]));
        _send(reply([ok, ..._currentValues(req.cmd)]));
      case Cmd.setVolume:
        if (p.length != 1 || p[0] > Protocol.maxVolume) {
          _send(reply([outOfRange, _status.volume]));
          return;
        }
        _status = _status.copyWith(volume: p[0]);
        _rememberVolume();
        _send(reply([ok, _status.volume]));
      case Cmd.setMute:
        if (p.length != 1 || p[0] > 1) {
          _send(reply([outOfRange, _status.isMuted ? 1 : 0]));
          return;
        }
        // 静音和音量各自独立：不改变音量值（第 5.6 节）。
        _status = _status.copyWith(isMuted: p[0] == 1);
        _send(reply([ok, _status.isMuted ? 1 : 0]));
    }
  }

  bool _known(int cmd) => const {
        Cmd.getDeviceInfo,
        Cmd.getSerial,
        Cmd.getState,
        Cmd.setGain,
        Cmd.setVolume,
        Cmd.setMute,
      }.contains(cmd);

  List<int> _currentValues(int cmd) => switch (cmd) {
        Cmd.getDeviceInfo => [
            protocolVersion,
            modelCode,
            firmware.major,
            firmware.minor,
            firmware.patch,
          ],
        Cmd.getSerial => serial.codeUnits,
        Cmd.getState => _status.encode(),
        Cmd.setGain => GainResult(gain: _status.gain, volume: _status.volume).encode(),
        Cmd.setVolume => [_status.volume],
        Cmd.setMute => [_status.isMuted ? 1 : 0],
        _ => const [],
      };

  void _switchGain(GainLevel gain) {
    _status = _status.copyWith(
      gain: gain,
      volume: volumePerGain ? _volumeByGain[gain] : null,
    );
  }

  void _rememberVolume() {
    if (volumePerGain) _volumeByGain[_status.gain] = _status.volume;
  }

  void _send(Frame frame) {
    if (!_connected || _incoming.isClosed) return;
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
}


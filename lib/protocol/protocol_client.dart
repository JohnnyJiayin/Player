import 'dart:async';
import 'dart:typed_data';

import '../models/output_mode.dart';
import '../models/output_target.dart';
import 'frame.dart';
import 'messages.dart';
import 'protocol_constants.dart';
import 'protocol_transport.dart';

// ---------------------------------------------------------------- 异常

/// 协议层的错误。
sealed class ProtocolException implements Exception {
  const ProtocolException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// 2 秒内没收到应答（第 7.2 节）。旧固件对 GET_DEVICE_INFO 也是这个表现。
class ProtocolTimeoutException extends ProtocolException {
  const ProtocolTimeoutException(this.cmd) : super('等待应答超时');

  final int cmd;

  @override
  String toString() => 'ProtocolTimeoutException(${Cmd.name(cmd)})';
}

/// 设备回了非 00 的状态码。
///
/// 设置类指令失败时，设备仍会在应答里带上当前的真实值（第 5 节），
/// 放在 [current] 里供界面恢复；解不出来时为 null。
class ProtocolStatusException extends ProtocolException {
  const ProtocolStatusException({
    required this.cmd,
    required this.status,
    required this.statusCode,
    this.current,
  }) : super('设备返回状态码 $statusCode');

  final int cmd;
  final ProtocolStatus status;
  final int statusCode;

  /// SET_GAIN → [OutputMode]，SET_VOLUME → int，SET_MUTE → bool，SET_OUTPUT → [OutputTarget]，
  /// GET_STATE → [DeviceStatus]。
  final Object? current;

  @override
  String toString() =>
      'ProtocolStatusException(${Cmd.name(cmd)}, ${status.name}, current: $current)';
}

/// 应答格式不对（长度、取值不符合协议）。
class ProtocolFormatException extends ProtocolException {
  const ProtocolFormatException(super.message, this.frame);
  final Frame frame;
}

/// 客户端已关闭，或通道断开。
class ProtocolClosedException extends ProtocolException {
  const ProtocolClosedException() : super('连接已关闭');
}

// ---------------------------------------------------------------- 握手结果

/// 建立控制时的识别结果（第 8 节第 2–4 步）。
sealed class HandshakeResult {
  const HandshakeResult();
}

/// 确认是我方设备，可以控制。
class HandshakeOk extends HandshakeResult {
  const HandshakeOk({required this.info, required this.status});

  final DeviceInfo info;
  final DeviceStatus status;
}

/// 设备需要升级固件（PRD D-08）：
/// GET_DEVICE_INFO 无应答（旧固件）、回了“协议版本不支持”，或固件版本低于要求。
class HandshakeNeedsFirmwareUpdate extends HandshakeResult {
  const HandshakeNeedsFirmwareUpdate(this.reason, {this.info});

  final FirmwareUpdateReason reason;

  /// 能读到设备信息时附上（版本过低的情况）。
  final DeviceInfo? info;
}

enum FirmwareUpdateReason { noResponse, protocolUnsupported, firmwareTooOld }

/// 设备的协议版本比 App 新：提示用户更新 App。
class HandshakeNeedsAppUpdate extends HandshakeResult {
  const HandshakeNeedsAppUpdate(this.info);
  final DeviceInfo info;
}

/// 回了应答但型号不是我方的（N-06：同款蓝牙模块的其他设备）。
class HandshakeNotOurDevice extends HandshakeResult {
  const HandshakeNotOurDevice(this.info);
  final DeviceInfo info;
}

// ---------------------------------------------------------------- 客户端

/// App 端的协议实现：编帧、分配序号、按序号匹配应答、超时与重发、分发主动上报。
///
/// 一个 [ProtocolClient] 对应一台已连接设备的一条透传通道。断开后丢弃，重连后新建一个。
class ProtocolClient {
  ProtocolClient(
    this._transport, {
    this.timeout = Protocol.responseTimeout,
    this.busyRetryDelay = Protocol.busyRetryDelay,
    this.noAck = false,
  }) {
    _subscription = _transport.incoming.listen(
      _onData,
      onError: (Object _) {},
      onDone: () => close(),
    );
  }

  final ProtocolTransport _transport;
  final Duration timeout;
  final Duration busyRetryDelay;

  /// 免应答模式（临时）：现在的样机固件收到指令不回应答，联调时用它确认指令能送到硬件。
  ///
  /// 打开后设置指令（SET_GAIN / SET_VOLUME / SET_MUTE / SET_OUTPUT）只发不等应答，
  /// 直接当作按请求的值执行成功；查询指令（GET_*）照常等应答。主动上报照常处理。
  /// 固件加上应答后不再需要；默认关闭，正式版走正常的应答流程。
  final bool noAck;

  late final StreamSubscription<Uint8List> _subscription;
  final _decoder = FrameDecoder();
  final _notifications = StreamController<DeviceNotification>.broadcast();
  final Map<int, _Pending> _pending = {};
  int _nextSeq = 1;
  bool _closed = false;

  /// 设备主动上报（NOTIFY_STATE）。
  Stream<DeviceNotification> get notifications => _notifications.stream;

  bool get isClosed => _closed;

  // ---------------------------------------------------------- 第 8 节：建立控制

  /// 按第 8 节的顺序识别设备：GET_DEVICE_INFO → GET_STATE。
  ///
  /// 设备没有序列号（Q7），本地设备列表用系统设备标识，不在这里读。
  /// [minFirmware]：低于此版本的固件当作需要升级（具体最低版本待定，见 PRD D-08）。
  /// GET_STATE 失败时照常抛异常，由调用方决定重试还是标为离线。
  Future<HandshakeResult> handshake({FirmwareVersion? minFirmware}) async {
    final DeviceInfo info;
    try {
      info = await getDeviceInfo();
    } on ProtocolTimeoutException {
      return const HandshakeNeedsFirmwareUpdate(FirmwareUpdateReason.noResponse);
    } on ProtocolStatusException catch (e) {
      if (e.status == ProtocolStatus.unsupportedVersion) {
        return const HandshakeNeedsFirmwareUpdate(
            FirmwareUpdateReason.protocolUnsupported);
      }
      rethrow;
    }

    if (info.model == null) return HandshakeNotOurDevice(info);
    if (info.protocolVersion > Protocol.version) {
      return HandshakeNeedsAppUpdate(info);
    }
    if (minFirmware != null && info.firmware < minFirmware) {
      return HandshakeNeedsFirmwareUpdate(FirmwareUpdateReason.firmwareTooOld,
          info: info);
    }

    final status = await getState();
    return HandshakeOk(info: info, status: status);
  }

  // ---------------------------------------------------------- 第 5 节：指令

  Future<DeviceInfo> getDeviceInfo() =>
      _call(Cmd.getDeviceInfo, const [], DeviceInfo.decode);

  /// GET_STATE（5.2）：输出模式、音量 0–64、静音。
  Future<DeviceStatus> getState() =>
      _call(Cmd.getState, const [], DeviceStatus.decode);

  /// SET_GAIN（5.3）：设置输出模式（增益 L/M/H 或 LO），返回切换后的实际模式。不改变音量（Q2）。
  Future<OutputMode> setOutputMode(OutputMode mode) =>
      _set(Cmd.setGain, [OutputModeCodec.encode(mode)], GainAckCodec.decode, mode);

  /// SET_VOLUME（5.4）：[volume] 必须在 0–64。返回设备实际设置的音量 0–64。
  ///
  /// 拖动刻度时只在换算后的硬件音量变化时调用，每 100ms 最多一次（第 7.2 节），由调用方节流。
  Future<int> setVolume(int volume) {
    RangeError.checkValueInInterval(volume, 0, Protocol.maxVolume, 'volume');
    return _set(Cmd.setVolume, [volume], VolumeCodec.decode, volume);
  }

  /// 返回设备实际的静音状态。
  Future<bool> setMute(bool muted) =>
      _set(Cmd.setMute, [muted ? 1 : 0], MuteCodec.decode, muted);

  /// SET_OUTPUT：切换输出方式 USB / 蓝牙，返回切换后的实际输出方式。
  /// 不影响增益、音量和静音（硬件方 2026-12-06 确认）。
  Future<OutputTarget> setOutputTarget(OutputTarget target) => _set(Cmd.setOutput,
      [OutputTargetCodec.encode(target)], OutputTargetCodec.decodeData, target);

  /// 关闭客户端：未完成的请求以 [ProtocolClosedException] 结束。不会关闭底层通道。
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final p in _pending.values) {
      p.fail(const ProtocolClosedException());
    }
    _pending.clear();
    await _subscription.cancel();
    await _notifications.close();
  }

  // ---------------------------------------------------------- 内部

  /// 设置指令。[noAck] 时只发不等应答，返回 [requested]（设备后来回的应答会被当作过期应答丢掉）。
  Future<T> _set<T>(
      int cmd, List<int> payload, T Function(List<int> data) decode, T requested) async {
    if (!noAck) return _call(cmd, payload, decode);
    _ensureOpen();
    await _transport.write(Frame(seq: _allocateSeq(), cmd: cmd, payload: payload).encode());
    return requested;
  }

  /// 发请求、等应答、处理状态码，并把数据解码成 [T]。
  Future<T> _call<T>(
      int cmd, List<int> payload, T Function(List<int> data) decode) async {
    final reply = await _request(cmd, payload);
    final data = reply.payload;
    final code = data.isEmpty ? -1 : data.first;
    final values = data.length > 1 ? data.sublist(1) : const <int>[];

    if (code == ProtocolStatus.success.code) {
      try {
        return decode(values);
      } on FormatException catch (e) {
        throw ProtocolFormatException(e.message, reply);
      }
    }
    if (code < 0) throw ProtocolFormatException('应答缺少状态码', reply);

    Object? current;
    if (values.isNotEmpty) {
      try {
        current = decode(values);
      } on FormatException {
        current = null;
      }
    }
    throw ProtocolStatusException(
      cmd: cmd,
      status: ProtocolStatus.fromCode(code),
      statusCode: code,
      current: current,
    );
  }

  /// 发一条请求，返回对应的应答帧（应答码或 ERROR 帧都算）。
  ///
  /// 第 7.1 节的自动重发：状态码 03（校验错误）立即重发一次，04（设备忙）200ms 后重发一次。
  /// 重发沿用原序号（第 7.2 节）。
  Future<Frame> _request(int cmd, List<int> payload) async {
    _ensureOpen();
    final seq = _allocateSeq();
    var checksumRetried = false;
    var busyRetried = false;
    while (true) {
      final reply = await _sendOnce(seq, cmd, payload);
      final code = reply.payload.isEmpty ? -1 : reply.payload.first;
      if (code == ProtocolStatus.checksumError.code && !checksumRetried) {
        checksumRetried = true;
        continue;
      }
      if (code == ProtocolStatus.busy.code && !busyRetried) {
        busyRetried = true;
        await Future<void>.delayed(busyRetryDelay);
        _ensureOpen();
        continue;
      }
      return reply;
    }
  }

  Future<Frame> _sendOnce(int seq, int cmd, List<int> payload) async {
    _ensureOpen();
    final pending = _Pending(cmd);
    _pending[seq] = pending;
    pending.timer = Timer(timeout, () {
      if (identical(_pending[seq], pending)) _pending.remove(seq);
      pending.fail(ProtocolTimeoutException(cmd));
    });
    try {
      await _transport.write(Frame(seq: seq, cmd: cmd, payload: payload).encode());
    } catch (e) {
      if (identical(_pending[seq], pending)) _pending.remove(seq);
      pending.fail(e);
    }
    return pending.completer.future;
  }

  /// 序号 01–FF 循环，跳过 00（留给主动上报）和仍在等待应答的序号。
  int _allocateSeq() {
    for (var i = 0; i < 0xFF; i++) {
      final seq = _nextSeq;
      _nextSeq = seq == 0xFF ? 1 : seq + 1;
      if (!_pending.containsKey(seq)) return seq;
    }
    throw StateError('同时等待应答的请求超过 255 条');
  }

  void _onData(Uint8List bytes) {
    if (_closed) return;
    for (final event in _decoder.add(bytes)) {
      // App 端收到坏帧时不回复，对应的请求会超时（第 7.2 节）。
      if (event is DecodedFrame) _onFrame(event.frame);
    }
  }

  void _onFrame(Frame frame) {
    if (frame.isNotify) {
      try {
        final n = DeviceNotification.decode(frame.cmd, frame.payload);
        if (n != null) _notifications.add(n);
      } on FormatException {
        // 格式不对的上报直接丢弃；下一次上报或 GET_STATE 会纠正界面。
      }
      return;
    }

    final pending = _pending[frame.seq];
    if (pending == null) return; // 已超时或重复的应答
    final matches = frame.cmd == Cmd.responseOf(pending.cmd) ||
        frame.cmd == Cmd.error;
    if (!matches) return;
    _pending.remove(frame.seq);
    pending.complete(frame);
  }

  void _ensureOpen() {
    if (_closed) throw const ProtocolClosedException();
  }
}

class _Pending {
  _Pending(this.cmd);

  final int cmd;
  final completer = Completer<Frame>();
  Timer? timer;

  void complete(Frame frame) {
    timer?.cancel();
    if (!completer.isCompleted) completer.complete(frame);
  }

  void fail(Object error) {
    timer?.cancel();
    if (!completer.isCompleted) completer.completeError(error);
  }
}

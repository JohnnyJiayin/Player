import 'dart:async';
import 'dart:typed_data';

import 'ble_log.dart';
import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/work_mode.dart';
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

  /// SET_GAIN → [Gain]，SET_VOLUME → int，SET_MUTE → bool，SET_WORK_MODE → [WorkMode]，
  /// SET_LO_MODE → bool（true = LO 模式），SET_EQ → [EqPoint]，
  /// SET_FILTER → [DigitalFilter]，GET_STATE → [DeviceStatus]。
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

/// 把查询失败的原因说成一句话，写进联调日志。
String describeProtocolFailure(ProtocolException e) => switch (e) {
      ProtocolTimeoutException() =>
        '超时，没收到能认的应答（上面没有“收到”就是设备没回；有“收到”就看上面红色那条原因）',
      ProtocolStatusException(:final statusCode, :final status) =>
        '设备回了状态码 ${hex([statusCode])}（${status.name}），应为 00',
      ProtocolFormatException(:final message, :final frame) =>
        '应答格式不对：$message（数据 ${hex(frame.payload)}）',
      ProtocolClosedException() => '连接已断开',
    };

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

/// GET_DEVICE_INFO 检验不通过：没应答、回了错误状态码（如 05 协议版本不支持）或应答格式不对。
/// 按硬件方的约定当作不是我方设备：调用方断开蓝牙，提示连接 Forms（2026-12-10）。不提示升级固件。
class HandshakeCheckFailed extends HandshakeResult {
  const HandshakeCheckFailed(this.cause);
  final ProtocolException cause;
}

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

/// App 端的协议实现：编帧、分配序号、匹配应答、超时与重发、分发主动上报。
///
/// **一次只等一条应答**（2026-12-10 和硬件方约定）：设备芯片是多核架构，应答带不回请求的序号，
/// 应答和上报的序号都填 00。所以 App 等上一条请求收到应答（或超时）后才发下一条，
/// 任何时候最多一条请求在等应答，收到应答码对得上的帧就是它的：
/// - 应答序号是 00：配给正在等的那条请求；
/// - 应答序号不是 00（以后固件能带回序号时）：还要和请求的序号一样，不一样的丢掉。
///
/// 排队还没发出去的同类请求只保留最新的一条（同一指令；SET_EQ 是同一频点），
/// 被替换的调用拿到最新那条的结果。拖音量时不会排起长队，界面不会越拖越慢。
///
/// 例外：拖音量中途的 SET_VOLUME 不等应答（硬件方 2026-12-13），见 [setVolume] 的 `waitForReply`；
/// SET_WORK_MODE 不等应答（设备切换工作模式会重启），见 [setWorkMode]。
///
/// 一个 [ProtocolClient] 对应一台已连接设备的一条透传通道。断开后丢弃，重连后新建一个。
class ProtocolClient {
  ProtocolClient(
    this._transport, {
    this.timeout = Protocol.responseTimeout,
    this.busyRetryDelay = Protocol.busyRetryDelay,
    this.noAck = false,
    BleLog? log,
  }) : _bleLog = log ?? BleLog.shared {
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
  /// 打开后设置指令（SET_GAIN / SET_VOLUME / SET_MUTE / SET_WORK_MODE / SET_LO_MODE / SET_EQ / SET_FILTER）
  /// 只发不等应答，直接当作按请求的值执行成功；查询指令（GET_*）照常等应答。主动上报照常处理。
  /// 固件加上应答后不再需要；默认关闭，正式版走正常的应答流程。
  final bool noAck;

  /// 联调日志（[BleLog]）；没打开时为 null。
  final BleLog? _bleLog;

  late final StreamSubscription<Uint8List> _subscription;
  final _decoder = FrameDecoder();
  final _notifications = StreamController<DeviceNotification>.broadcast();

  /// 排队等着发的请求，按先后顺序。
  final List<_Job> _queue = [];

  /// 正在等应答的那条请求（最多一条）。
  _Pending? _inFlight;

  /// 不等应答发出去、应答还没到的指令条数，按指令码记。
  final Map<int, int> _unconfirmed = {};
  bool _pumping = false;
  int _nextSeq = 1;
  bool _closed = false;

  /// 设备主动上报（NOTIFY_STATE）。
  Stream<DeviceNotification> get notifications => _notifications.stream;

  bool get isClosed => _closed;

  // ---------------------------------------------------------- 第 8 节：建立控制

  /// 按第 8 节的顺序识别设备：GET_DEVICE_INFO → GET_STATE。
  ///
  /// 设备没有序列号（Q7），本地设备列表用系统设备标识，不在这里读。
  ///
  /// GET_DEVICE_INFO 检验不通过（没应答、错误状态码、格式不对）→ [HandshakeCheckFailed]。
  /// GET_STATE 失败、握手中途断开照常抛 [ProtocolException]，由调用方断开、稍后重试。
  Future<HandshakeResult> handshake() async {
    final DeviceInfo info;
    try {
      info = await getDeviceInfo();
    } on ProtocolClosedException {
      rethrow;
    } on ProtocolException catch (e) {
      return HandshakeCheckFailed(e);
    }

    if (info.model == null) return HandshakeNotOurDevice(info);
    if (info.protocolVersion > Protocol.version) {
      return HandshakeNeedsAppUpdate(info);
    }

    final status = await getState();
    return HandshakeOk(info: info, status: status);
  }

  // ---------------------------------------------------------- 第 5 节：指令

  Future<DeviceInfo> getDeviceInfo() =>
      _call(Cmd.getDeviceInfo, const [], DeviceInfo.decode);

  /// GET_STATE（5.2）：增益、音量 0–64、静音、工作模式、LO 模式、滤波器、低电量。
  Future<DeviceStatus> getState() =>
      _call(Cmd.getState, const [], DeviceStatus.decode);

  /// SET_GAIN（5.3）：设置增益 L/M/H，返回切换后的实际档位。不改变音量（Q2），也不改变 LO 模式：
  /// LO 模式下要先 [setLoMode] (false) 再调它（第 8 节）。
  Future<Gain> setGain(Gain gain) =>
      _set(Cmd.setGain, [GainCodec.encode(gain)], GainCodec.decodeData, gain);

  /// SET_VOLUME（5.4）：[volume] 必须在 0–64。返回设备实际设置的音量 0–64。
  ///
  /// 拖动刻度时只在换算后的硬件音量变化时调用，每 100ms 最多一次（第 7.2 节），由调用方节流。
  ///
  /// [waitForReply] 为 false：拖动中途用（硬件方 2026-12-13：拖的时候照发，让声音跟着变，但不要每条都检验应答，
  /// 只检验松手最后一条）。照常排队，轮到时发出去就算完成，不等应答，返回 [volume]。
  /// 这些指令的应答晚到时，不会被当成之后那条等应答的 SET_VOLUME 的应答（见 [_isUnconfirmedReply]）。
  Future<int> setVolume(int volume, {bool waitForReply = true}) {
    RangeError.checkValueInInterval(volume, 0, Protocol.maxVolume, 'volume');
    return _set(Cmd.setVolume, [volume], VolumeCodec.decode, volume, waitForReply: waitForReply);
  }

  /// 返回设备实际的静音状态。
  Future<bool> setMute(bool muted) =>
      _set(Cmd.setMute, [muted ? 1 : 0], MuteCodec.decode, muted);

  /// SET_WORK_MODE（5.7）：切换工作模式 USB / 蓝牙。
  ///
  /// 不等应答（2026-12-15）：设备切换工作模式会重启，来不及回应答。照常排队，发出去就返回 [mode]。
  /// 设备重启时蓝牙断开，这个客户端随之作废；切换结果以重连后握手时 GET_STATE 读到的为准。
  /// 设备要是重启前还回了应答，会被当作不等应答那几条的应答丢掉（见 [_isUnconfirmedReply]）。
  Future<WorkMode> setWorkMode(WorkMode mode) => _set(
      Cmd.setWorkMode, [WorkModeCodec.encode(mode)], WorkModeCodec.decodeData, mode,
      waitForReply: false);

  /// SET_LO_MODE（5.8）：[lineOut] 为 true 切到 LO 模式，false 回到增益模式。返回切换后的实际模式。
  Future<bool> setLoMode(bool lineOut) =>
      _set(Cmd.setLoMode, [LoModeCodec.encode(lineOut)], LoModeCodec.decodeData, lineOut);

  /// SET_EQ（5.9）：设置一个频点的增益，返回设备设置后的实际值。
  ///
  /// 硬件方 2026-12-10：除了下发的 SET_EQ，回复里都不带 EQ。所以应答只有状态码时，
  /// 成功就按请求的值算；应答里带了频点和增益（文档 5.9 的写法）就以应答为准。
  ///
  /// 拖动 EQ 滑块时每 100ms 最多一次（第 7.2 节），由调用方节流。
  Future<EqPoint> setEq(EqPoint point) => _set(
        Cmd.setEq,
        EqCodec.encodePoint(point),
        (data) => data.isEmpty ? point : EqCodec.decodePoint(data),
        point,
      );

  /// SET_FILTER（5.10）：切换数字滤波器，返回切换后的实际滤波器。不改变其他状态。
  Future<DigitalFilter> setFilter(DigitalFilter filter) =>
      _set(Cmd.setFilter, [FilterCodec.encode(filter)], FilterCodec.decodeData, filter);

  /// 关闭客户端：未完成的请求以 [ProtocolClosedException] 结束。不会关闭底层通道。
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _inFlight?.fail(const ProtocolClosedException());
    _inFlight = null;
    for (final job in _queue) {
      job.completer.completeError(const ProtocolClosedException());
    }
    _queue.clear();
    _unconfirmed.clear();
    await _subscription.cancel();
    await _notifications.close();
  }

  // ---------------------------------------------------------- 内部

  /// 设置指令。[noAck] 时只发不等应答，返回 [requested]（设备后来回的应答会被当作过期应答丢掉）。
  /// [waitForReply] 为 false 时照常排队，发出去就返回 [requested]，不等应答（见 [setVolume]）。
  Future<T> _set<T>(int cmd, List<int> payload, T Function(List<int> data) decode, T requested,
      {bool waitForReply = true}) async {
    if (noAck) {
      _ensureOpen();
      await _write(Frame(seq: _allocateSeq(), cmd: cmd, payload: payload));
      return requested;
    }
    if (!waitForReply) {
      await _enqueue(_Job(cmd, payload, waitForReply: false));
      return requested;
    }
    return _call(cmd, payload, decode);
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
        _log('${Cmd.name(cmd)} 应答格式不对：${_why(e)}（数据 ${hex(reply.payload)}）');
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
  /// 请求先排队，等前面的请求都结束后再发（见类注释）。队里已经有一条同类请求还没发出时，
  /// 用这条替换它：旧的从队里拿掉，新的排到队尾，旧调用拿到新请求的结果。
  Future<Frame> _request(int cmd, List<int> payload) async =>
      (await _enqueue(_Job(cmd, payload)))!;

  /// 排队。等应答的请求返回应答帧，不等应答的发出去后返回 null。
  Future<Frame?> _enqueue(_Job job) {
    _ensureOpen();
    final i = _queue.indexWhere((j) => j.sameKind(job));
    if (i >= 0) _queue.removeAt(i).completer.complete(job.completer.future);
    _queue.add(job);
    _pump();
    return job.completer.future;
  }

  /// 按顺序一条一条发队里的请求。
  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty && !_closed) {
        final job = _queue.removeAt(0);
        try {
          if (job.waitForReply) {
            job.completer.complete(await _exchange(job.cmd, job.payload));
          } else {
            await _write(Frame(seq: _allocateSeq(), cmd: job.cmd, payload: job.payload),
                note: '（不等应答）');
            _unconfirmed.update(job.cmd, (n) => n + 1, ifAbsent: () => 1);
            job.completer.complete(null);
          }
        } catch (e, st) {
          job.completer.completeError(e, st);
        }
      }
    } finally {
      _pumping = false;
    }
  }

  /// 发一条请求并等它的应答。
  ///
  /// 第 7.1 节的自动重发：状态码 03（校验错误）立即重发一次，04（设备忙）200ms 后重发一次。
  /// 重发沿用原序号（第 7.2 节）。
  Future<Frame> _exchange(int cmd, List<int> payload) async {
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
    final pending = _Pending(seq, cmd, payload);
    _inFlight = pending;
    pending.timer = Timer(timeout, () {
      _log('${Cmd.name(cmd)} ${timeout.inMilliseconds}ms 内没收到能认的应答，超时');
      if (identical(_inFlight, pending)) _inFlight = null;
      // 前面不等应答的那几条，应答到现在还没来的，就当不会来了，免得把以后的应答当成它们的。
      _unconfirmed.remove(cmd);
      pending.fail(ProtocolTimeoutException(cmd));
    });
    try {
      await _write(Frame(seq: seq, cmd: cmd, payload: payload));
    } catch (e) {
      if (identical(_inFlight, pending)) _inFlight = null;
      pending.fail(e);
    }
    return pending.completer.future;
  }

  /// 序号 01–FF 循环，跳过 00（留给主动上报）。设备不看序号，只用来对日志和兼容以后能带回序号的固件。
  int _allocateSeq() {
    final seq = _nextSeq;
    _nextSeq = seq == 0xFF ? 1 : seq + 1;
    return seq;
  }

  Future<void> _write(Frame frame, {String note = ''}) {
    final bytes = frame.encode();
    _log('发送 ${Cmd.name(frame.cmd)}$note：${hex(bytes)}');
    return _transport.write(bytes);
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// [frame] 是不是前面不等应答发出去的那几条之一的应答（是的话不检验，丢掉）。
  ///
  /// 设备按顺序执行、按顺序回应答，但带不回序号：松手那条在等应答时，先到的可能是拖动中途那几条的。
  /// 所以那几条的应答还没到齐时，同一指令的应答一律算它们的；只有“成功、数据和正在等的请求一样”
  /// 的应答直接算正在等的那条（中途有应答丢了也不会一直对不上，等到超时）。
  bool _isUnconfirmedReply(Frame frame) {
    for (final MapEntry(key: cmd, value: count) in _unconfirmed.entries) {
      if (count == 0 || frame.cmd != Cmd.responseOf(cmd)) continue;
      final pending = _inFlight;
      final data = frame.payload;
      if (pending != null &&
          pending.cmd == cmd &&
          data.isNotEmpty &&
          data.first == ProtocolStatus.success.code &&
          _sameBytes(data.sublist(1), pending.payload)) {
        _unconfirmed.remove(cmd);
        return false;
      }
      _unconfirmed[cmd] = count - 1;
      _log('${Cmd.name(cmd)} 的应答是前面不等应答的那几条的，不检验：${hex(data)}');
      return true;
    }
    return false;
  }

  /// 格式错误的原因，带上出问题的那个值（十六进制）。
  static String _why(FormatException e) {
    final v = e.source;
    return v is int ? '${e.message}，收到 ${hex([v])}（十进制 $v）' : e.message;
  }

  void _log(String message) => _bleLog?.add(message);

  /// 坏帧具体哪里不对。CRC 按协议从版本号算到数据最后一个字节（帧头、CRC、帧尾不算）。
  static String _corruption(CorruptedFrame f) {
    final reasons = [
      if (!f.crcOk)
        'CRC 不对：帧里是 ${hex([f.receivedCrc])}，应为 ${hex([f.expectedCrc])}'
            '（CRC-8/SMBUS，从版本号算到数据最后一个字节，共 ${f.bytes.length - 5} 字节）',
      if (!f.tailOk) '帧尾不是 AA 55：收到 ${hex(f.bytes.sublist(f.bytes.length - 2))}',
    ];
    return reasons.join('；');
  }

  void _onData(Uint8List bytes) {
    if (_closed) return;
    _log('收到：${hex(bytes)}');
    for (final event in _decoder.add(bytes)) {
      switch (event) {
        case DecodedFrame(:final frame):
          _onFrame(frame);
        case final CorruptedFrame bad:
          // App 端收到坏帧时不回复，对应的请求会超时（第 7.2 节）。
          _log('丢掉一帧 ${Cmd.name(bad.cmd)}：${_corruption(bad)}');
      }
    }
  }

  void _onFrame(Frame frame) {
    if (frame.isNotify) {
      try {
        final n = DeviceNotification.decode(frame.cmd, frame.payload);
        if (n != null) _notifications.add(n);
      } on FormatException catch (e) {
        // 格式不对的上报直接丢弃；下一次上报或 GET_STATE 会纠正界面。
          _log('丢掉一条上报 ${Cmd.name(frame.cmd)}：${_why(e)}（数据 ${hex(frame.payload)}）');
      }
      return;
    }

    if (_isUnconfirmedReply(frame)) return;

    // 应答：配给正在等的那条请求。没有在等的（已超时、重复的应答）就丢掉。
    final pending = _inFlight;
    if (pending == null) return;
    // 设备带不回序号，应答填 00；带回了序号的，要和请求的一样。
    if (frame.seq != Protocol.notifySeq && frame.seq != pending.seq) {
      _log('丢掉一条应答：序号 ${frame.seq} 既不是 00 也不是请求的 ${pending.seq}');
      return;
    }
    final matches = frame.cmd == Cmd.responseOf(pending.cmd) ||
        frame.cmd == Cmd.error;
    if (!matches) {
      _log('丢掉一条应答：指令码 ${hex([frame.cmd])}，正在等的是 ${Cmd.name(pending.cmd)} 的应答'
          ' ${hex([Cmd.responseOf(pending.cmd)])}');
      return;
    }
    _inFlight = null;
    pending.complete(frame);
  }

  void _ensureOpen() {
    if (_closed) throw const ProtocolClosedException();
  }
}

/// 排队等着发的一条请求。
class _Job {
  _Job(this.cmd, this.payload, {this.waitForReply = true});

  final int cmd;
  final List<int> payload;

  /// false：发出去就算完成，不等应答（见 [ProtocolClient.setVolume]、[ProtocolClient.setWorkMode]）。
  final bool waitForReply;

  /// 等应答的完成时是应答帧，不等应答的是 null。
  final completer = Completer<Frame?>();

  /// 同类请求：同一指令、同样等不等应答；SET_EQ 还要是同一频点（不同频点是不同的设置）。
  bool sameKind(_Job other) =>
      cmd == other.cmd &&
      waitForReply == other.waitForReply &&
      (cmd != Cmd.setEq || (payload.isNotEmpty && other.payload.isNotEmpty &&
          payload.first == other.payload.first));
}

/// 已经发出、正在等应答的请求。
class _Pending {
  _Pending(this.seq, this.cmd, this.payload);

  final int seq;
  final int cmd;
  final List<int> payload;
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

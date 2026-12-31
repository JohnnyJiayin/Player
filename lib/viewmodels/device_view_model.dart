import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/work_mode.dart';
import '../protocol/volume_scale.dart';
import '../services/device_service.dart';

/// 控制主页的状态。只依赖抽象的 [DeviceService]。
///
/// 界面上显示的增益、静音和音量数值，一律来自 Service 推送的 [state]。
/// 唯一的例外是音量（指针和数字）：拖动时它必须跟着手指走，
/// 所以拖动中和"等待设备回传最终值"的这段时间里，用 [sliderVolume] 显示手指位置。
class DeviceViewModel extends ChangeNotifier {
  DeviceViewModel(this._service)
      : _devices = _service.devices,
        _current = _service.currentDevice,
        _state = _service.state,
        _bluetooth = _service.bluetoothStatus {
    _subscriptions.addAll([
      _service.devicesStream.listen(_onDevices),
      _service.currentDeviceStream.listen(_onCurrentDevice),
      _service.stateStream.listen(_onState),
      _service.bluetoothStatusStream.listen(_onBluetooth),
      _service.notFormsDevices.listen((_) {
        if (!_disposed) _notForms.add(null);
      }),
    ]);
    _checkLowBattery();
  }

  /// D-03 低电量横幅的文字。
  static const lowBatteryMessage = '设备电量低，请及时充电';

  /// C-06 的提示文字。
  static const commandFailedMessage = '设置失败，请重试';

  /// 自动连上的设备不是 Forms、已经断开时的提示。
  static const notFormsMessage = '连接的设备不是 Forms 播放器，已断开。请连接 Forms';

  /// 拖动时 setVolume 的最小调用间隔。
  static const volumeThrottle = Duration(milliseconds: 100);

  /// 松手后等待设备回传的最长时间，超时后滑块回到 Service 的值。
  static const _pendingVolumeTimeout = Duration(milliseconds: 800);

  final DeviceService _service;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  List<Device> _devices;
  Device? _current;
  DeviceState _state;
  BluetoothStatus _bluetooth;
  final _commandFailures = StreamController<void>.broadcast();
  final _notForms = StreamController<void>.broadcast();

  bool _isDraggingVolume = false;
  int? _pendingVolume;
  Timer? _pendingVolumeTimer;
  Timer? _throttleTimer;
  int? _queuedVolume;

  /// 这次拖动里最近一次下发的界面音量；还没下发过是 null。
  /// 拖动中途下发的都不等应答，所以不是 null 就说明松手时还要发一条等应答的。
  int? _lastSentVolume;

  /// 设备列表：在线在前，离线在后，组内保持原顺序。
  List<Device> get devices {
    final online = _devices.where((d) => d.isOnline);
    final offline = _devices.where((d) => !d.isOnline);
    return List.unmodifiable([...online, ...offline]);
  }

  Device? get currentDevice => _current;

  bool get isOnline => _current?.isOnline ?? false;

  /// 当前设备在线并且能控制（不是“需要更新 App”）。控制项是否可用看这个。
  bool get canControl => _current?.canControl ?? false;

  /// 当前设备在线但不能控制的原因（D-08）；没有问题时为 null。
  DeviceProblem? get problem => _current?.problem;

  /// 手机蓝牙的状态：关着或没权限时，界面上的提示文字不一样。
  BluetoothStatus get bluetoothStatus => _bluetooth;

  /// 指令失败（C-06）：每失败一次发一个事件，界面提示 [commandFailedMessage]。
  /// 这时界面上的值已经恢复成设备当前的值。
  Stream<void> get commandFailures => _commandFailures.stream;

  /// 自动连上的设备不是 Forms，已经断开：每次发一个事件，界面提示 [notFormsMessage]。
  Stream<void> get notFormsDetected => _notForms.stream;

  /// 一台设备都没有（没有在线设备，也没有历史设备）。
  bool get hasNoDevice => _devices.isEmpty && _current == null;

  /// 没有任何在线设备（D-07：显示“请打开播放器，并放在手机附近”）。
  bool get hasNoOnlineDevice => !_devices.any((d) => d.isOnline);

  DeviceState get state => _state;
  /// 旋钮的档位 L / M / H。
  Gain get gain => _state.gain;

  /// 旋钮下方 LO 开关在 LO 一侧。
  bool get isLineOut => _state.isLineOut;

  /// 旋钮能不能转：设备能控制，并且在增益模式。LO 模式下旋钮置灰，和离线时一样（C-02）。
  bool get canAdjustGain => canControl && !isLineOut;
  bool get isMuted => _state.isMuted;

  /// 工作模式（USB / 蓝牙），以设备回传为准（C-08）。
  WorkMode get workMode => _state.workMode;

  /// 数字滤波器，以设备回传为准。
  DigitalFilter get filter => _state.filter;

  /// 当前设备能控制并且报了低电量：设备卡片显示低电量图标（D-03）。恢复正常后消失。
  bool get isLowBattery => canControl && _state.isLowBattery;

  /// 主页顶部的低电量横幅（D-03）。同一台设备每次连接只弹一次：
  /// 用户关掉、电量恢复正常、切换到别的设备都会收起，这次连接里不会再弹；断开重连后再报低电量才会再弹。
  bool get showLowBatteryBanner => _lowBatteryBanner;

  bool _lowBatteryBanner = false;

  /// 这次连接里已经弹过横幅的设备。设备离线时移除。
  final Set<String> _lowBatteryWarned = {};

  /// LO 模式下音量完全不能调：不显示数字，刻度窗指针停在设备里存的音量不动（不跳到 100），
  /// 也不下发 SET_VOLUME。切回 L / M / H 后接着用原来的音量。
  bool get isVolumeFixed => _state.isLineOut;

  /// 用来显示的音量数值：设备回传的音量。
  int get volume => _state.volume;

  /// 音量指针（滑块圆点 / 刻度窗指针）的位置，也是音量数字显示的值：拖动中跟着手指，
  /// 松手后等设备回传（失败时退回设备的值）。LO 模式下停在设备回传的音量，拖到一半的值作废。
  int get sliderVolume =>
      isVolumeFixed ? _state.volume : _pendingVolume ?? _state.volume;

  /// 能控制、未静音、且不是 LO 输出时才能调音量。
  bool get canAdjustVolume => canControl && !isMuted && !isVolumeFixed;

  // ---------------------------------------------------------------- 设备

  Future<void> selectDevice(String deviceId) async {
    if (deviceId == _current?.id) return;
    await _guard(_service.selectDevice(deviceId));
  }

  /// 重新找一遍设备：回到前台、打开设备列表时调用（D-01）。
  Future<void> refresh() => _guard(_service.refresh());

  /// App 退到后台：停止查找设备。
  void suspend() => _service.suspend();

  // ---------------------------------------------------------------- 增益 / 静音 / 工作模式 / 滤波器

  /// 旋钮三档 L / M / H，只在增益模式 下能转（C-02）。
  void setGain(Gain gain) {
    if (!canAdjustGain) return;
    _guard(_service.setGain(gain));
  }

  /// 旋钮下方的 LO 开关：下发 SET_LO_MODE，界面等设备回传后再变（C-02）。
  void setLoMode(bool lineOut) {
    if (!canControl || lineOut == isLineOut) return;
    _guard(_service.setLoMode(lineOut));
  }

  /// 切换工作模式 USB / 蓝牙：下发 SET_WORK_MODE（C-08）。设备切换会重启、不回应答，
  /// 发出去界面就变；之后以设备重连或 10 秒后补读到的工作模式为准（见 BleDeviceService.setWorkMode）。
  void setWorkMode(WorkMode mode) {
    if (!canControl || mode == workMode) return;
    _guard(_service.setWorkMode(mode));
  }

  /// 切换数字滤波器：下发 SET_FILTER，界面等设备回传后再变。
  void setFilter(DigitalFilter filter) {
    if (!canControl || filter == this.filter) return;
    _guard(_service.setFilter(filter));
  }

  /// 用户关掉低电量横幅。这次连接里不会再弹。
  void dismissLowBatteryBanner() {
    if (!_lowBatteryBanner) return;
    _lowBatteryBanner = false;
    notifyListeners();
  }

  void setMuted(bool muted) {
    if (!canControl) return;
    _guard(_service.setMuted(muted));
  }

  // ---------------------------------------------------------------- 音量

  void onVolumeChangeStart(double value) {
    if (!canAdjustVolume) return;
    _isDraggingVolume = true;
    _pendingVolumeTimer?.cancel();
    // 每次拖动都以设备当前音量为起点比较（期间设备按键可能改过音量）。
    _lastSentVolume = null;
  }

  /// 拖动中：圆点跟手；只有换算后的硬件音量变了才调 setVolume，每 [volumeThrottle] 最多一次。
  /// 这些都不等应答（声音跟着变就行），松手那条才等应答、检验（硬件方 2026-12-13）。
  void onVolumeChanged(double value) {
    if (!canAdjustVolume) return;
    _isDraggingVolume = true;
    final v = _toVolume(value);
    if (v != _pendingVolume) {
      _pendingVolume = v;
      notifyListeners();
    }
    _throttledSetVolume(v);
  }

  /// 松手：取消节流中排队的值，发一条等应答的最终值。
  /// 拖动中途发过（那几条没检验）就一定发，哪怕和最后发的那条一样；
  /// 一条都没发过时，最终值和设备当前的不同才发：已经在 100 或 0 时继续往外拖、点按当前刻度，都不下发。
  void onVolumeChangeEnd(double value) {
    if (!canControl || !_isDraggingVolume) return;
    _isDraggingVolume = false;
    _cancelThrottle();
    final v = _toVolume(value);
    _commitVolume(v);
  }

  /// 需要时发出最终值，并让滑块停在这个位置，直到设备回传或超时。
  void _commitVolume(int v) {
    _pendingVolume = v;
    if (_lastSentVolume != null || v != _state.volume) _sendVolume(v, waitForReply: true);
    _pendingVolumeTimer?.cancel();
    _pendingVolumeTimer = Timer(_pendingVolumeTimeout, () {
      _pendingVolume = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void _throttledSetVolume(int v) {
    if (_throttleTimer == null) {
      if (_changesDeviceVolume(v)) {
        _sendVolume(v, waitForReply: false);
        _throttleTimer = Timer(volumeThrottle, _onThrottleTick);
      }
    } else {
      _queuedVolume = v;
    }
  }

  void _onThrottleTick() {
    _throttleTimer = null;
    final queued = _queuedVolume;
    _queuedVolume = null;
    if (queued != null && _changesDeviceVolume(queued)) {
      _sendVolume(queued, waitForReply: false);
      _throttleTimer = Timer(volumeThrottle, _onThrottleTick);
    }
  }

  /// [v] 换算后的硬件音量和最近一次下发的（还没下发过就和设备当前的）不同。
  bool _changesDeviceVolume(int v) =>
      uiToDevice(v) != uiToDevice(_lastSentVolume ?? _state.volume);

  void _cancelThrottle() {
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _queuedVolume = null;
  }

  void _sendVolume(int v, {required bool waitForReply}) {
    _lastSentVolume = v;
    final seq = ++_volumeSeq;
    // 只有最后发出的那条音量指令失败，才把指针拉回设备当前值；
    // 拖动中途某一条失败、后面的成功时，指针不动。
    _guard(_service.setVolume(v, waitForReply: waitForReply), onFailed: () {
      if (seq != _volumeSeq || _isDraggingVolume) return;
      _pendingVolumeTimer?.cancel();
      _pendingVolumeTimer = null;
      _pendingVolume = null;
    });
  }

  /// 发出过的音量指令的编号，用来认出“最后一条”。
  int _volumeSeq = 0;

  int _toVolume(double value) => value.round().clamp(0, 100);

  void _resetVolumeInteraction() {
    _cancelThrottle();
    _pendingVolumeTimer?.cancel();
    _pendingVolumeTimer = null;
    _pendingVolume = null;
    _lastSentVolume = null;
    _isDraggingVolume = false;
  }

  // ---------------------------------------------------------------- EQ
  //
  // EQ 界面目前隐藏（`FeatureFlags.eq`），这里的逻辑先做好、有测试，硬件好了直接打开。

  /// 界面上显示的 EQ：拖动中和等设备回传时是手指的位置，其余时候是设备回传的。
  /// 不知道设备有没有 EQ 时为 null。
  EqSettings? get eq => _pendingEq ?? _state.eq;

  bool get supportsEq => _state.eq != null;

  /// EQ 滑块和重置能不能用。
  bool get canAdjustEq => canControl && supportsEq;

  EqSettings? _pendingEq;
  EqSettings? _lastSentEq;
  EqSettings? _queuedEq;
  bool _isDraggingEq = false;
  Timer? _eqThrottleTimer;
  Timer? _pendingEqTimer;
  int _eqSeq = 0;

  /// 所有频点恢复成 0 dB：每个不是 0 dB 的频点各发一条 SET_EQ（协议一次只设一个频点）。
  void resetEq() {
    final current = eq;
    if (!canAdjustEq || current == null || current.isFlat) return;
    _resetEqInteraction();
    _commitEq(EqSettings.flat);
  }

  /// 开始拖某个 EQ 滑块。
  void onEqChangeStart() {
    if (!canAdjustEq) return;
    _isDraggingEq = true;
    _pendingEqTimer?.cancel();
    _lastSentEq = null;
  }

  /// 拖动第 [band] 个频点：滑块跟手，每 [volumeThrottle] 最多下发一次 SET_EQ（第 7.2 节）。
  void onEqBandChanged(int band, double db) {
    final current = eq;
    if (!canAdjustEq || current == null) return;
    _isDraggingEq = true;
    final next = current.withBand(band, db);
    if (next != _pendingEq) {
      _pendingEq = next;
      notifyListeners();
    }
    if (_eqThrottleTimer == null) {
      if (_changesDeviceEq(next)) {
        _sendEq(next);
        _eqThrottleTimer = Timer(volumeThrottle, _onEqThrottleTick);
      }
    } else {
      _queuedEq = next;
    }
  }

  /// 松手：取消排队的值，最终值和最近一次下发的不同时再发一次。
  void onEqChangeEnd() {
    if (!canControl || !_isDraggingEq) return;
    _isDraggingEq = false;
    _cancelEqThrottle();
    final last = _pendingEq;
    if (last != null) _commitEq(last);
  }

  void _onEqThrottleTick() {
    _eqThrottleTimer = null;
    final queued = _queuedEq;
    _queuedEq = null;
    if (queued != null && _changesDeviceEq(queued)) {
      _sendEq(queued);
      _eqThrottleTimer = Timer(volumeThrottle, _onEqThrottleTick);
    }
  }

  /// 和最近一次下发的（没有的话是设备回传的）相比，有改动的频点。
  List<int> _eqChanges(EqSettings v) => v.changedBands(_lastSentEq ?? _state.eq ?? EqSettings.flat);

  bool _changesDeviceEq(EqSettings v) => _eqChanges(v).isNotEmpty;

  /// 需要时发出 [v]，并让界面停在这个值，直到设备回传或超时。
  void _commitEq(EqSettings v) {
    _pendingEq = v;
    if (_changesDeviceEq(v)) _sendEq(v);
    _pendingEqTimer?.cancel();
    _pendingEqTimer = Timer(_pendingVolumeTimeout, () {
      _pendingEq = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// 有改动的频点各发一条 SET_EQ（拖动时一般只有一个）。
  void _sendEq(EqSettings v) {
    final changes = _eqChanges(v);
    _lastSentEq = v;
    for (final band in changes) {
      final seq = ++_eqSeq;
      // 只有最后发出的那条失败才把界面拉回设备当前值（同音量）。
      _guard(_service.setEq(EqPoint(band, v.bands[band])), onFailed: () {
        if (seq != _eqSeq || _isDraggingEq) return;
        _pendingEqTimer?.cancel();
        _pendingEqTimer = null;
        _pendingEq = null;
      });
    }
  }

  void _cancelEqThrottle() {
    _eqThrottleTimer?.cancel();
    _eqThrottleTimer = null;
    _queuedEq = null;
  }

  void _resetEqInteraction() {
    _cancelEqThrottle();
    _pendingEqTimer?.cancel();
    _pendingEqTimer = null;
    _pendingEq = null;
    _lastSentEq = null;
    _isDraggingEq = false;
  }

  // ---------------------------------------------------------------- Service 推送

  void _onDevices(List<Device> devices) {
    _devices = devices;
    // 离线（或已删除）的设备：下次连上算新的一次连接，低电量横幅可以再弹。
    final online = {for (final d in devices) if (d.isOnline) d.id};
    _lowBatteryWarned.removeWhere((id) => !online.contains(id));
    notifyListeners();
  }

  void _onCurrentDevice(Device? device) {
    if (device?.id != _current?.id) {
      _resetVolumeInteraction();
      _resetEqInteraction();
      _lowBatteryBanner = false;
    }
    _current = device;
    if (!canControl) {
      _resetVolumeInteraction();
      _resetEqInteraction();
      _lowBatteryBanner = false;
      if (device != null && !device.isOnline) _lowBatteryWarned.remove(device.id);
    }
    notifyListeners();
  }

  /// D-03：当前设备报了低电量、这次连接还没弹过横幅时弹出；恢复正常时收起。
  void _checkLowBattery() {
    final id = _current?.id;
    if (!isLowBattery || id == null) {
      _lowBatteryBanner = false;
      return;
    }
    if (_lowBatteryWarned.add(id)) _lowBatteryBanner = true;
  }

  void _onBluetooth(BluetoothStatus status) {
    _bluetooth = status;
    notifyListeners();
  }

  void _onState(DeviceState state) {
    _state = state;
    _checkLowBattery();
    // 切到 LO（App 里切或设备上按键切）时，手上还没做完的音量操作作废。
    if (isVolumeFixed) _resetVolumeInteraction();
    if (!_isDraggingVolume && _pendingVolume == state.volume) {
      _pendingVolume = null;
      _pendingVolumeTimer?.cancel();
      _pendingVolumeTimer = null;
    }
    if (state.eq == null) {
      _resetEqInteraction();
    } else if (!_isDraggingEq && _pendingEq == state.eq) {
      _pendingEq = null;
      _pendingEqTimer?.cancel();
      _pendingEqTimer = null;
    }
    notifyListeners();
  }

  Future<void> _guard(Future<void> call, {VoidCallback? onFailed}) async {
    try {
      await call;
    } on DeviceOfflineException catch (e) {
      debugPrint('Device offline: $e');
    } on DeviceCommandException catch (e) {
      // C-06：Service 已经把设备当前的值重新推过来了，这里只通知界面提示。
      debugPrint('Device command failed: $e');
      if (_disposed) return;
      onFailed?.call();
      _commandFailures.add(null);
      notifyListeners();
    } catch (e, st) {
      debugPrint('DeviceService call failed: $e\n$st');
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subscriptions) {
      s.cancel();
    }
    _cancelThrottle();
    _pendingVolumeTimer?.cancel();
    _cancelEqThrottle();
    _pendingEqTimer?.cancel();
    _commandFailures.close();
    _notForms.close();
    super.dispose();
  }
}

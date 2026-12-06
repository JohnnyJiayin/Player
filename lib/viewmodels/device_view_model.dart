import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/gain.dart';
import '../models/work_mode.dart';
import '../protocol/volume_scale.dart';
import '../services/device_service.dart';

/// 控制主页的状态。只依赖抽象的 [DeviceService]。
///
/// 界面上显示的增益、静音和音量数值，一律来自 Service 推送的 [state]。
/// 唯一的例外是音量滑块的圆点：拖动时它必须跟着手指走，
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
    ]);
    _checkLowBattery();
  }

  /// D-03 低电量横幅的文字。
  static const lowBatteryMessage = '设备电量低，请及时充电';

  /// C-06 的提示文字。
  static const commandFailedMessage = '设置失败，请重试';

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

  bool _isDraggingVolume = false;
  int? _pendingVolume;
  Timer? _pendingVolumeTimer;
  Timer? _throttleTimer;
  int? _queuedVolume;

  /// 最近一次下发的界面音量换算成的硬件音量（[uiToDevice]）。
  int? _lastSentDeviceVolume;

  /// 设备列表：在线在前，离线在后，组内保持原顺序。
  List<Device> get devices {
    final online = _devices.where((d) => d.isOnline);
    final offline = _devices.where((d) => !d.isOnline);
    return List.unmodifiable([...online, ...offline]);
  }

  Device? get currentDevice => _current;

  bool get isOnline => _current?.isOnline ?? false;

  /// 当前设备在线并且能控制（不是“需要升级固件”）。控制项是否可用看这个。
  bool get canControl => _current?.canControl ?? false;

  /// 当前设备在线但不能控制的原因（D-08）；没有问题时为 null。
  DeviceProblem? get problem => _current?.problem;

  /// 手机蓝牙的状态：关着或没权限时，界面上的提示文字不一样。
  BluetoothStatus get bluetoothStatus => _bluetooth;

  /// 指令失败（C-06）：每失败一次发一个事件，界面提示 [commandFailedMessage]。
  /// 这时界面上的值已经恢复成设备当前的值。
  Stream<void> get commandFailures => _commandFailures.stream;

  /// 一台设备都没有（没有在线设备，也没有历史设备）。
  bool get hasNoDevice => _devices.isEmpty && _current == null;

  /// 没有任何在线设备（D-07：显示“请在系统蓝牙设置中连接设备”）。
  bool get hasNoOnlineDevice => !_devices.any((d) => d.isOnline);

  DeviceState get state => _state;
  /// 旋钮的档位 L / M / H。
  Gain get gain => _state.gain;

  /// 旋钮下方 G | LO 开关在 LO 一侧。
  bool get isLineOut => _state.isLineOut;

  /// 旋钮能不能转：设备能控制，并且在增益模式 G。LO 模式下旋钮置灰，和离线时一样（C-02）。
  bool get canAdjustGain => canControl && !isLineOut;
  bool get isMuted => _state.isMuted;

  /// 工作模式（USB / 蓝牙），以设备回传为准（C-08）。
  WorkMode get workMode => _state.workMode;

  /// 当前设备能控制并且报了低电量：设备卡片显示低电量图标（D-03）。恢复正常后消失。
  bool get isLowBattery => canControl && _state.isLowBattery;

  /// 主页顶部的低电量横幅（D-03）。同一台设备每次连接只弹一次：
  /// 用户关掉、电量恢复正常、切换到别的设备都会收起，这次连接里不会再弹；断开重连后再报低电量才会再弹。
  bool get showLowBatteryBanner => _lowBatteryBanner;

  bool _lowBatteryBanner = false;

  /// 这次连接里已经弹过横幅的设备。设备离线时移除。
  final Set<String> _lowBatteryWarned = {};

  /// LO 模式下音量固定在 [lineOutVolume]，不能调：界面一律显示这个值，也不下发 SET_VOLUME。
  /// 设备里存的音量不动，切回 L / M / H 后显示的还是原来的音量。
  bool get isVolumeFixed => _state.isLineOut;

  /// LO 输出时界面显示的音量。
  static const lineOutVolume = DeviceState.maxVolume;

  /// 用来显示的音量数值：设备回传的音量；LO 输出时固定为 [lineOutVolume]。
  int get volume => isVolumeFixed ? lineOutVolume : _state.volume;

  /// 音量指针（滑块圆点 / 刻度窗指针）的位置。
  int get sliderVolume =>
      isVolumeFixed ? lineOutVolume : _pendingVolume ?? _state.volume;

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

  // ---------------------------------------------------------------- 增益 / 静音 / 工作模式

  /// 旋钮三档 L / M / H，只在增益模式 G 下能转（C-02）。
  void setGain(Gain gain) {
    if (!canAdjustGain) return;
    _guard(_service.setGain(gain));
  }

  /// 旋钮下方的 G | LO 开关：下发 SET_LO_MODE，界面等设备回传后再变（C-02）。
  void setLoMode(bool lineOut) {
    if (!canControl || lineOut == isLineOut) return;
    _guard(_service.setLoMode(lineOut));
  }

  /// 切换工作模式 USB / 蓝牙：下发 SET_WORK_MODE，界面等设备回传后再变（C-08）。
  void setWorkMode(WorkMode mode) {
    if (!canControl || mode == workMode) return;
    _guard(_service.setWorkMode(mode));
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
    _lastSentDeviceVolume = null;
  }

  /// 拖动中：圆点跟手；只有换算后的硬件音量变了才调 setVolume，每 [volumeThrottle] 最多一次。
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

  /// 松手：取消节流中排队的值，再把最终值发一次。
  void onVolumeChangeEnd(double value) {
    if (!canControl || !_isDraggingVolume) return;
    _isDraggingVolume = false;
    _cancelThrottle();
    final v = _toVolume(value);
    _commitVolume(v);
  }

  /// 发出最终值，并让滑块停在这个位置，直到设备回传或超时。
  void _commitVolume(int v) {
    _pendingVolume = v;
    _sendVolume(v);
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
        _sendVolume(v);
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
      _sendVolume(queued);
      _throttleTimer = Timer(volumeThrottle, _onThrottleTick);
    }
  }

  /// [v] 换算后的硬件音量和最近一次下发的（还没下发过就和设备当前的）不同。
  bool _changesDeviceVolume(int v) =>
      uiToDevice(v) != (_lastSentDeviceVolume ?? uiToDevice(_state.volume));

  void _cancelThrottle() {
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _queuedVolume = null;
  }

  void _sendVolume(int v) {
    _lastSentDeviceVolume = uiToDevice(v);
    final seq = ++_volumeSeq;
    // 只有最后发出的那条音量指令失败，才把指针拉回设备当前值；
    // 拖动中途某一条失败、后面的成功时，指针不动。
    _guard(_service.setVolume(v), onFailed: () {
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
    _lastSentDeviceVolume = null;
    _isDraggingVolume = false;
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
      _lowBatteryBanner = false;
    }
    _current = device;
    if (!canControl) {
      _resetVolumeInteraction();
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
    _commandFailures.close();
    super.dispose();
  }
}

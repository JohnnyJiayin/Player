import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/output_mode.dart';
import '../services/device_service.dart';

/// 控制主页的状态。只依赖抽象的 [DeviceService]。
///
/// 界面上显示的输出模式、静音和音量数值，一律来自 Service 推送的 [state]。
/// 唯一的例外是音量滑块的圆点：拖动时它必须跟着手指走，
/// 所以拖动中和"等待设备回传最终值"的这段时间里，用 [sliderVolume] 显示手指位置。
class DeviceViewModel extends ChangeNotifier {
  DeviceViewModel(this._service)
      : _devices = _service.devices,
        _current = _service.currentDevice,
        _state = _service.state {
    _subscriptions.addAll([
      _service.devicesStream.listen(_onDevices),
      _service.currentDeviceStream.listen(_onCurrentDevice),
      _service.stateStream.listen(_onState),
    ]);
  }

  /// 拖动时 setVolume 的最小调用间隔。
  static const volumeThrottle = Duration(milliseconds: 100);

  /// 松手后等待设备回传的最长时间，超时后滑块回到 Service 的值。
  static const _pendingVolumeTimeout = Duration(milliseconds: 800);

  /// 从低增益切到高增益时的提示（PRD C-02），显示 [highGainHintDuration] 后消失。
  static const highGainHint = '已切换到高增益，声音会变大';
  static const highGainHintDuration = Duration(seconds: 2);

  final DeviceService _service;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  List<Device> _devices;
  Device? _current;
  DeviceState _state;

  bool _isDraggingVolume = false;
  int? _pendingVolume;
  Timer? _pendingVolumeTimer;
  Timer? _throttleTimer;
  int? _queuedVolume;
  int? _lastSentVolume;

  /// 用户在 App 里调高增益、正在等设备回传的目标档位。回传到这一档时才提示。
  OutputMode? _pendingHighGain;

  bool _showHighGainHint = false;
  Timer? _highGainHintTimer;

  /// 设备列表：在线在前，离线在后，组内保持原顺序。
  List<Device> get devices {
    final online = _devices.where((d) => d.isOnline);
    final offline = _devices.where((d) => !d.isOnline);
    return List.unmodifiable([...online, ...offline]);
  }

  Device? get currentDevice => _current;

  bool get isOnline => _current?.isOnline ?? false;

  /// 一台设备都没有（没有在线设备，也没有历史设备）。
  bool get hasNoDevice => _devices.isEmpty && _current == null;

  /// 没有任何在线设备（D-07：显示“请在系统蓝牙设置中连接设备”）。
  bool get hasNoOnlineDevice => !_devices.any((d) => d.isOnline);

  DeviceState get state => _state;
  OutputMode get outputMode => _state.outputMode;
  bool get isMuted => _state.isMuted;

  /// 是否显示 [highGainHint]。
  bool get showHighGainHint => _showHighGainHint;

  /// 设备回传的音量，用来显示数值。
  int get volume => _state.volume;

  /// 音量指针（滑块圆点 / 刻度窗指针）的位置。
  int get sliderVolume => _pendingVolume ?? _state.volume;

  /// 在线且未静音时才能调音量。
  bool get canAdjustVolume => isOnline && !isMuted;

  // ---------------------------------------------------------------- 设备

  Future<void> selectDevice(String deviceId) async {
    if (deviceId == _current?.id) return;
    await _guard(_service.selectDevice(deviceId));
  }

  /// 设置本地名称（D-10）；[name] 为空白时清除，恢复显示蓝牙名称。
  Future<void> renameDevice(String deviceId, String name) async {
    final trimmed = name.trim();
    await _guard(
        _service.renameDevice(deviceId, trimmed.isEmpty ? null : trimmed));
  }

  // ---------------------------------------------------------------- 输出模式 / 静音

  /// 旋钮转到某一档：L / M / H 是增益模式，LO 是 LO 输出（PRD C-02）。
  ///
  /// 只有在这里把增益调高（L→M、M→H、L→H）才会提示 [highGainHint]；
  /// 转到 LO、从 LO 转回、设备按键引起的变化（NOTIFY_STATE）、切换设备都不提示。
  Future<void> setOutputMode(OutputMode mode) async {
    if (!isOnline) return;
    final from = _state.outputMode;
    final raisesGain = from.isGain && mode.isGain && mode.index > from.index;
    _pendingHighGain = raisesGain ? mode : null;
    final ok = await _guard(_service.setOutputMode(mode));
    // 调用失败（离线、超时）就不再等回传；成功时由下一次状态推送决定是否提示。
    if (!ok && _pendingHighGain == mode) _pendingHighGain = null;
  }

  void setMuted(bool muted) {
    if (!isOnline) return;
    _guard(_service.setMuted(muted));
  }

  // ---------------------------------------------------------------- 音量

  void onVolumeChangeStart(double value) {
    if (!canAdjustVolume) return;
    _isDraggingVolume = true;
    _pendingVolumeTimer?.cancel();
  }

  /// 拖动中：圆点跟手，setVolume 节流，每 [volumeThrottle] 最多一次。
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
    if (!isOnline || !_isDraggingVolume) return;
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
      if (v != _lastSentVolume) _sendVolume(v);
      _throttleTimer = Timer(volumeThrottle, _onThrottleTick);
    } else {
      _queuedVolume = v;
    }
  }

  void _onThrottleTick() {
    _throttleTimer = null;
    final queued = _queuedVolume;
    _queuedVolume = null;
    if (queued != null && queued != _lastSentVolume) {
      _sendVolume(queued);
      _throttleTimer = Timer(volumeThrottle, _onThrottleTick);
    }
  }

  void _cancelThrottle() {
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _queuedVolume = null;
  }

  void _sendVolume(int v) {
    _lastSentVolume = v;
    _guard(_service.setVolume(v));
  }

  int _toVolume(double value) =>
      value.round().clamp(0, DeviceState.maxVolume);

  void _resetVolumeInteraction() {
    _cancelThrottle();
    _pendingVolumeTimer?.cancel();
    _pendingVolumeTimer = null;
    _pendingVolume = null;
    _lastSentVolume = null;
    _isDraggingVolume = false;
  }

  // ---------------------------------------------------------------- Service 推送

  void _onDevices(List<Device> devices) {
    _devices = devices;
    notifyListeners();
  }

  void _onCurrentDevice(Device? device) {
    if (device?.id != _current?.id) {
      _resetVolumeInteraction();
      _pendingHighGain = null;
      _hideHighGainHint();
    }
    _current = device;
    if (!isOnline) _resetVolumeInteraction();
    notifyListeners();
  }

  void _onState(DeviceState state) {
    _state = state;
    // 用户调高增益后的下一次回传：回到的正是目标档位才提示。
    final pending = _pendingHighGain;
    _pendingHighGain = null;
    if (pending != null && state.outputMode == pending) _flashHighGainHint();
    if (!_isDraggingVolume && _pendingVolume == state.volume) {
      _pendingVolume = null;
      _pendingVolumeTimer?.cancel();
      _pendingVolumeTimer = null;
    }
    notifyListeners();
  }

  void _flashHighGainHint() {
    _showHighGainHint = true;
    _highGainHintTimer?.cancel();
    _highGainHintTimer = Timer(highGainHintDuration, () {
      _showHighGainHint = false;
      notifyListeners();
    });
  }

  void _hideHighGainHint() {
    _highGainHintTimer?.cancel();
    _highGainHintTimer = null;
    _showHighGainHint = false;
  }

  /// 吞掉 Service 调用的异常，返回是否成功。
  Future<bool> _guard(Future<void> call) async {
    try {
      await call;
      return true;
    } on DeviceOfflineException catch (e) {
      debugPrint('Device offline: $e');
    } catch (e, st) {
      debugPrint('DeviceService call failed: $e\n$st');
    }
    return false;
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _cancelThrottle();
    _pendingVolumeTimer?.cancel();
    _highGainHintTimer?.cancel();
    super.dispose();
  }
}

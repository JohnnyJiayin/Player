import 'dart:async';

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/gain_level.dart';
import 'device_service.dart';

/// 内置 2 台在线设备、1 台离线设备。
/// 每次 set 调用延迟 [responseDelay]（默认 100ms）后通过 Stream 推送新状态，模拟设备回传。
///
/// 和真实设备一致（2026-12-03 与硬件方确认）：每个增益档位各自记一个音量，
/// 切档后音量变成该档上次的音量；音量 97–100 照常保存和回传。
class MockDeviceService implements DeviceService {
  MockDeviceService({this.responseDelay = const Duration(milliseconds: 100)}) {
    _currentId = _devices.first.id;
  }

  final Duration responseDelay;

  final List<Device> _devices = [
    const Device(
      id: 'dev-01',
      name: 'FORMS',
      serialNumber: 'BTP-2405-0012',
      isOnline: true,
      battery: 82,
    ),
    const Device(
      id: 'dev-02',
      name: '便携播放器',
      serialNumber: 'BTP-2411-0387',
      isOnline: true,
      battery: 46,
    ),
    const Device(
      id: 'dev-03',
      name: '书房播放器',
      serialNumber: 'BTP-2309-0154',
      isOnline: false,
      battery: 15,
    ),
  ];

  final Map<String, DeviceState> _states = {
    'dev-01': const DeviceState(gain: GainLevel.mid, volume: 42, isMuted: false),
    'dev-02': const DeviceState(gain: GainLevel.high, volume: 65, isMuted: false),
    'dev-03': const DeviceState(gain: GainLevel.low, volume: 30, isMuted: true),
  };

  /// 每台设备、每个档位记住的音量。没记过的档位沿用切档前的音量。
  final Map<String, Map<GainLevel, int>> _gainVolumes = {};

  late String _currentId;

  final _devicesController = StreamController<List<Device>>.broadcast();
  final _currentController = StreamController<Device?>.broadcast();
  final _stateController = StreamController<DeviceState>.broadcast();
  final Set<Timer> _timers = {};
  bool _disposed = false;

  @override
  List<Device> get devices => List.unmodifiable(_devices);

  @override
  Device? get currentDevice => _find(_currentId);

  @override
  DeviceState get state => _states[_currentId] ?? const DeviceState.initial();

  @override
  Stream<List<Device>> get devicesStream => _devicesController.stream;

  @override
  Stream<Device?> get currentDeviceStream => _currentController.stream;

  @override
  Stream<DeviceState> get stateStream => _stateController.stream;

  @override
  Future<void> selectDevice(String deviceId) {
    if (_find(deviceId) == null) {
      return Future.error(ArgumentError.value(deviceId, 'deviceId', '未知设备'));
    }
    return _afterDelay(() {
      _currentId = deviceId;
      _currentController.add(currentDevice);
      _stateController.add(state);
    });
  }

  @override
  Future<void> setGain(GainLevel gain) => _updateState((id, s) {
        final saved = _volumesOf(id);
        saved[s.gain] = s.volume;
        return s.copyWith(gain: gain, volume: saved[gain] ?? s.volume);
      });

  @override
  Future<void> setVolume(int volume) => _updateState((id, s) {
        final v = volume.clamp(0, 100);
        _volumesOf(id)[s.gain] = v;
        return s.copyWith(volume: v);
      });

  @override
  Future<void> setMuted(bool muted) =>
      _updateState((_, s) => s.copyWith(isMuted: muted));

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    _devicesController.close();
    _currentController.close();
    _stateController.close();
  }

  Map<GainLevel, int> _volumesOf(String id) =>
      _gainVolumes.putIfAbsent(id, () => {});

  Device? _find(String id) {
    for (final d in _devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// [change] 拿到的是发起调用时的设备 id，不受延迟期间切换设备的影响。
  Future<void> _updateState(
      DeviceState Function(String id, DeviceState current) change) {
    final id = _currentId;
    final device = _find(id);
    if (device == null || !device.isOnline) {
      return Future.error(DeviceOfflineException(id));
    }
    return _afterDelay(() {
      final next = change(id, _states[id] ?? const DeviceState.initial());
      _states[id] = next;
      // 回传期间如果已经切换了设备，就不推送给界面。
      if (id == _currentId) _stateController.add(next);
    });
  }

  /// 模拟设备的往返延迟。
  Future<void> _afterDelay(void Function() action) {
    final completer = Completer<void>();
    late final Timer timer;
    timer = Timer(responseDelay, () {
      _timers.remove(timer);
      if (!_disposed) action();
      completer.complete();
    });
    _timers.add(timer);
    return completer.future;
  }
}

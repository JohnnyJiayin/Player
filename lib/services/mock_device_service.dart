import 'dart:async';

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/nearby_device.dart';
import '../models/work_mode.dart';
import '../protocol/protocol_constants.dart';
import '../protocol/volume_scale.dart';
import 'device_history_store.dart';
import 'device_name_store.dart';
import 'device_service.dart';

/// 默认内置 2 台在线设备、1 台离线设备；[devices] 可以指定设备列表（例如空列表，演示“没有设备”）。
/// 每次 set 调用延迟 [responseDelay]（默认 100ms）后通过 Stream 推送新状态，模拟设备回传。
///
/// 和协议一致（默认的设备都支持 EQ，初始全部 0 dB）：增益 L / M / H（旋钮）和 LO 模式（LO 开关）是两个字段，各改各的；
/// 增益和音量互相独立，切换不改变音量；工作模式 USB / 蓝牙；设备只报是否低电量；
/// 设备没有序列号，用系统设备标识区分。
///
/// 音量：界面是 0–100，“设备”里存的是硬件音量 0–64，按 `volume_scale.dart` 换算，
/// 和以后真实的 BLE Service 一样：下发前 [uiToDevice]，回传后 [uiForDeviceVolume]
/// （换算结果和设备回传相同就保留界面当前值，否则显示 [deviceToUi]）。
///
/// 历史设备（D-06）：设备被选为当前设备且在线时写入 [history]；
/// 启动时从 [history] 里补出列表里没有的设备，作为离线设备显示。
/// 本地名称（D-10）：启动时从 [names] 读出，[renameDevice] 时写入。
class MockDeviceService implements DeviceService {
  MockDeviceService({
    this.responseDelay = const Duration(milliseconds: 100),
    List<Device>? devices,
    Map<String, DeviceState>? states,
    DeviceHistoryStore? history,
    DeviceNameStore? names,
    DateTime Function()? clock,
  })  : _history = history ?? InMemoryDeviceHistoryStore(),
        _names = names ?? InMemoryDeviceNameStore(),
        _clock = clock ?? DateTime.now {
    if (devices != null) {
      _devices
        ..clear()
        ..addAll(devices);
      _states.clear();
    }
    if (states != null) _states.addAll(states);
    _currentId = _devices.isEmpty ? null : _devices.first.id;
    ready = _restore();
  }

  final Duration responseDelay;
  final DeviceHistoryStore _history;
  final DeviceNameStore _names;
  final DateTime Function() _clock;

  /// 启动时读取历史记录和本地名称完成。测试里 await 它再断言。
  late final Future<void> ready;

  /// id 是系统设备标识，这里用 Android 风格的 MAC 地址演示。
  static const defaultDevices = <Device>[
    Device(id: 'C0:49:EF:00:00:01', name: 'FORMS', isOnline: true),
    Device(id: 'C0:49:EF:00:00:02', name: '便携播放器', isOnline: true),
    Device(id: 'C0:49:EF:00:00:03', name: '书房播放器', isOnline: false),
  ];

  final List<Device> _devices = [...defaultDevices];

  final Map<String, DeviceState> _states = {
    'C0:49:EF:00:00:01':
        const DeviceState(gain: Gain.mid, volume: 50, isMuted: false, eq: EqSettings.flat), // 硬件 32
    'C0:49:EF:00:00:02':
        const DeviceState(gain: Gain.high, volume: 65, isMuted: false, eq: EqSettings.flat), // 硬件 41
    'C0:49:EF:00:00:03':
        const DeviceState(gain: Gain.low, volume: 30, isMuted: true, eq: EqSettings.flat), // 硬件 19
  };

  /// 每台“设备”实际的硬件音量 0–64。
  final Map<String, int> _deviceVolumes = {};

  /// 设备音量键每次改变的硬件音量。
  static const volumeKeyStep = 4;

  /// 某台设备当前的硬件音量 0–64（测试用）。
  int deviceVolumeOf(String deviceId) =>
      _deviceVolumes[deviceId] ??
      uiToDevice((_states[deviceId] ?? const DeviceState.initial()).volume);

  String? _currentId;

  final _devicesController = StreamController<List<Device>>.broadcast();
  final _currentController = StreamController<Device?>.broadcast();
  final _stateController = StreamController<DeviceState>.broadcast();
  final Set<Timer> _timers = {};
  bool _disposed = false;

  @override
  List<Device> get devices => List.unmodifiable(_devices);

  @override
  Device? get currentDevice => _currentId == null ? null : _find(_currentId!);

  @override
  DeviceState get state => _states[_currentId] ?? const DeviceState.initial();

  @override
  Stream<List<Device>> get devicesStream => _devicesController.stream;

  @override
  Stream<Device?> get currentDeviceStream => _currentController.stream;

  @override
  Stream<DeviceState> get stateStream => _stateController.stream;

  @override
  BluetoothStatus get bluetoothStatus => BluetoothStatus.ready;

  @override
  Stream<BluetoothStatus> get bluetoothStatusStream => const Stream.empty();

  final _notFormsController = StreamController<String>.broadcast();

  @override
  Stream<String> get notFormsDevices => _notFormsController.stream;

  /// 模拟自动连上的设备不是 Forms、已断开。
  void simulateNotForms(String deviceId) => _notFormsController.add(deviceId);

  /// Mock 的设备列表是固定的，没有可找的。
  @override
  Future<void> refresh() async {}

  @override
  void suspend() {}

  /// 下一条 set 指令失败（C-06）：延迟后把当前值重新推一遍，再抛 [DeviceCommandException]。
  void failNextCommand() => _failNext = true;

  bool _failNext = false;

  @override
  Future<void> selectDevice(String deviceId) {
    if (_find(deviceId) == null) {
      return Future.error(ArgumentError.value(deviceId, 'deviceId', '未知设备'));
    }
    return _afterDelay(() {
      _currentId = deviceId;
      _currentController.add(currentDevice);
      _stateController.add(state);
      unawaited(_recordCurrent());
    });
  }

  /// “添加设备”页扫描到的假设备：一台 FORMS、一台别家设备、一台没有名称的。
  static const nearbyDevices = <NearbyDevice>[
    NearbyDevice(id: 'C0:49:EF:00:00:09', name: 'FORMS', rssi: -52, isPlayer: true),
    NearbyDevice(id: 'D8:3A:DD:11:22:33', name: 'Mi Band 7', rssi: -70),
    NearbyDevice(id: '5C:F3:70:AA:BB:CC', name: '', rssi: -88),
  ];

  /// 延迟 [responseDelay] 后给出 [nearbyDevices]，然后结束。
  @override
  Stream<List<NearbyDevice>> scanNearby() async* {
    await Future<void>.delayed(responseDelay);
    if (_disposed) return;
    yield [
      for (final d in nearbyDevices)
        NearbyDevice(
          id: d.id,
          name: d.name,
          rssi: d.rssi,
          isPlayer: d.isPlayer,
          isAdded: _find(d.id) != null,
        ),
    ];
  }

  /// 只有 [nearbyDevices] 里名称是 FORMS 的能加进来，其他的抛 [DeviceNotSupportedException]。
  @override
  Future<void> addDevice(String deviceId) async {
    await Future<void>.delayed(responseDelay);
    if (_disposed) return;
    if (_find(deviceId) == null) {
      final nearby = nearbyDevices.where((d) => d.id == deviceId).firstOrNull;
      if (nearby == null || !nearby.isPlayer) throw DeviceNotSupportedException(deviceId);
      _devices.add(Device(id: deviceId, name: nearby.name, isOnline: true));
      _devicesController.add(devices);
    }
    _currentId = deviceId;
    _currentController.add(currentDevice);
    _stateController.add(state);
    unawaited(_recordCurrent());
  }

  /// 增益和音量、LO 模式互相独立：只改增益。
  @override
  Future<void> setGain(Gain gain) => _updateState((s) => s.copyWith(gain: gain));

  /// LO 模式下增益档位保留，关掉 LO 时旋钮回到原来的档位。
  @override
  Future<void> setLoMode(bool lineOut) =>
      _updateState((s) => s.copyWith(isLineOut: lineOut));

  /// 界面音量用 [uiToDevice] 换成硬件音量下发；设备应答实际音量后再换回界面音量。
  @override
  Future<void> setVolume(int volume, {bool waitForReply = true}) {
    final id = _currentId;
    return _updateState((s) {
      final ui = volume.clamp(0, uiVolumeMax);
      final ack = uiToDevice(ui); // 模拟设备：照单全收，应答实际值
      if (id != null) _deviceVolumes[id] = ack;
      return s.copyWith(volume: uiForDeviceVolume(ack, currentUi: ui));
    });
  }

  /// 模拟设备上的音量键（NOTIFY_STATE）：硬件音量加减 [volumeKeyStep]，到 0 / 64 为止，
  /// 界面显示 [deviceToUi] 的结果。
  void pressVolumeKey({required bool up}) {
    final id = _currentId;
    if (id == null) return;
    final s = _states[id] ?? const DeviceState.initial();
    final device = (deviceVolumeOf(id) + (up ? volumeKeyStep : -volumeKeyStep))
        .clamp(0, Protocol.maxVolume);
    _deviceVolumes[id] = device;
    final next = s.copyWith(volume: uiForDeviceVolume(device, currentUi: s.volume));
    _states[id] = next;
    _stateController.add(next);
  }

  @override
  Future<void> setMuted(bool muted) =>
      _updateState((s) => s.copyWith(isMuted: muted));

  /// 工作模式和其他控制互相独立：只改工作模式。
  @override
  Future<void> setWorkMode(WorkMode mode) =>
      _updateState((s) => s.copyWith(workMode: mode));

  /// EQ 和其他控制互相独立：只改这一个频点。
  @override
  Future<void> setEq(EqPoint point) =>
      _updateState((s) => s.copyWith(eq: () => (s.eq ?? EqSettings.flat).withPoint(point)));

  /// 滤波器和其他控制互相独立：只改滤波器。
  @override
  Future<void> setFilter(DigitalFilter filter) =>
      _updateState((s) => s.copyWith(filter: filter));

  /// 模拟设备上切换工作模式（设备发 NOTIFY_STATE）。
  void switchWorkModeOnDevice(WorkMode mode) =>
      _changeOnDevice((s) => s.copyWith(workMode: mode));

  /// 模拟当前设备的低电量状态变化（设备发 NOTIFY_STATE）。状态没变时不推送。
  void setLowBatteryOnDevice(bool low) {
    if (state.isLowBattery == low) return;
    _changeOnDevice((s) => s.copyWith(isLowBattery: low));
  }

  /// 当前设备上发生的变化，马上推给界面（相当于 NOTIFY_STATE）。
  void _changeOnDevice(DeviceState Function(DeviceState current) change) {
    final id = _currentId;
    if (id == null) return;
    final next = change(_states[id] ?? const DeviceState.initial());
    _states[id] = next;
    _stateController.add(next);
  }

  @override
  Future<void> renameDevice(String deviceId, String? localName) async {
    final name = localName?.trim();
    final value = name == null || name.isEmpty ? null : name;
    final i = _devices.indexWhere((d) => d.id == deviceId);
    if (i < 0) throw ArgumentError.value(deviceId, 'deviceId', '未知设备');
    _devices[i] = _devices[i].copyWith(localName: () => value);
    _devicesController.add(devices);
    if (deviceId == _currentId) _currentController.add(currentDevice);
    await _names.save(deviceId, value);
  }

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
    _notFormsController.close();
  }

  /// 启动时：列表里没有的历史设备补成离线设备，套上本地名称；当前设备在线就记一次“最近使用”。
  Future<void> _restore() async {
    final entries = await _history.load();
    final names = await _names.load();
    if (_disposed) return;
    final known = {for (final d in _devices) d.id};
    final restored = [
      for (final e in entries)
        if (!known.contains(e.deviceId))
          Device(id: e.deviceId, name: e.name, isOnline: false),
    ];
    _devices.addAll(restored);
    var renamed = false;
    for (var i = 0; i < _devices.length; i++) {
      final localName = names[_devices[i].id];
      if (localName != null) {
        _devices[i] = _devices[i].copyWith(localName: () => localName);
        renamed = true;
      }
    }
    if (restored.isNotEmpty || renamed) {
      _currentId ??= restored.isEmpty ? null : restored.first.id;
      _devicesController.add(devices);
      _currentController.add(currentDevice);
    }
    await _recordCurrent();
  }

  /// 当前设备在线时写入历史（D-06）。
  Future<void> _recordCurrent() async {
    final d = currentDevice;
    if (d == null || !d.isOnline) return;
    await _history.upsert(DeviceHistoryEntry(
      deviceId: d.id,
      name: d.name,
      lastUsedAt: _clock(),
    ));
  }

  Device? _find(String id) {
    for (final d in _devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// 改的是发起调用时的那台设备，不受延迟期间切换设备的影响。
  Future<void> _updateState(DeviceState Function(DeviceState current) change) {
    final id = _currentId;
    final device = id == null ? null : _find(id);
    if (id == null || device == null || !device.canControl) {
      return Future.error(DeviceOfflineException(id));
    }
    if (_failNext) {
      _failNext = false;
      return _afterDelay(() {
        if (id == _currentId) _stateController.add(_states[id] ?? const DeviceState.initial());
      }).then((_) => throw const DeviceCommandException('模拟失败'));
    }
    return _afterDelay(() {
      final next = change(_states[id] ?? const DeviceState.initial());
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

import 'dart:async';
import 'dart:typed_data';

import '../models/gain.dart';
import '../models/work_mode.dart';
import '../protocol/messages.dart';
import '../protocol/protocol_constants.dart';
import '../protocol/simulated_dsp.dart';
import 'ble_central.dart';

/// 一台模拟的蓝牙外设：蓝牙模块（透传）+ [SimulatedDsp]。
class SimulatedPeripheral {
  SimulatedPeripheral({
    required this.id,
    this.name = Protocol.deviceName,
    SimulatedDsp? dsp,
    this.systemConnected = true,
    this.poweredOn = true,
    this.hasTransparentService = true,
    this.rssi = -60,
  }) : dsp = dsp ?? SimulatedDsp();

  /// 系统设备标识（Android 风格的 MAC 地址）。
  final String id;

  /// 蓝牙名称。
  final String name;
  final SimulatedDsp dsp;

  /// 已经在系统蓝牙设置里连上（[BleCentral.systemDevices] 能查到）。
  /// 为 false 时设备只是开着机在广播，要靠扫描才能找到（#74）。
  bool systemConnected;

  /// 开机并且在蓝牙范围内。
  bool poweredOn;

  /// 有没有透传服务 FFE0。没有的是别家的蓝牙设备。
  final bool hasTransparentService;

  /// 扫描时报的信号强度（dBm）。
  int rssi;
}

/// 模拟的手机蓝牙（[BleCentral]），固件样机到位之前用它联调（#22）。
///
/// 上面挂若干台 [SimulatedPeripheral]，行为和真机一致：
/// - [systemDevices] 只返回系统里已连接的；[scan] 只扫到开着机、还没连上的
/// - 连上之后要先打开 TX 通知才收得到设备的数据
/// - [powerOff] 模拟设备关机 / 走远：连接断开并发出断开事件；[powerOn] 之后能重新找到
/// - 设备切换工作模式后重启（[SimulatedDsp.restarts]）：连接断开，[restartTime] 之后重新开机
/// - [setAdapterState]、[permissionDenied] 模拟蓝牙关闭和没有权限
///
/// 整套 App（`BleDeviceService` → `BleProtocolTransport` → `ProtocolClient`）跑在它上面，
/// 走的是和真机相同的代码。
class SimulatedBleCentral implements BleCentral {
  SimulatedBleCentral({
    Iterable<SimulatedPeripheral> peripherals = const [],
    this.latency = const Duration(milliseconds: 20),
    this.restartTime = const Duration(seconds: 2),
    BleAdapterState adapterState = BleAdapterState.on,
  }) : _adapter = adapterState {
    for (final p in peripherals) {
      add(p);
    }
  }

  /// 演示用的一组设备（`flutter run --dart-define=DEVICE=sim`）。和真机一样，
  /// BLE 都没被系统连上（系统设置里连的是传统蓝牙音频），全靠 App 扫描发现（#74）：
  /// - 两台新固件的 FORMS；第二台工作在蓝牙模式、电量低（D-03）
  /// - 一台旧固件的 FORMS：连得上，但不应答 → 握手检验不通过，断开，提示请连接 Forms，稍后重试
  /// - 一台先关着机的 FORMS：在模拟器面板里开机后，App 扫描到并连上
  /// - 一台同样用 FFE0 透传的别家设备：不会自动连；在“添加设备”页手动选它，握手时型号不对 →
  ///   提示不是我们的播放器（N-06）
  /// - 一个手环和一台没有名称的设备：没有透传服务，只在“添加设备”页的列表里出现
  factory SimulatedBleCentral.demo() => SimulatedBleCentral(
        latency: const Duration(milliseconds: 150),
        peripherals: [
          SimulatedPeripheral(id: 'C0:49:EF:00:00:01', systemConnected: false, rssi: -48),
          SimulatedPeripheral(
            id: 'C0:49:EF:00:00:02',
            systemConnected: false,
            rssi: -67,
            dsp: SimulatedDsp(
              initial: const DeviceStatus(
                gain: Gain.high,
                volume: 41,
                isMuted: false,
                workMode: WorkMode.bluetooth,
                isLowBattery: true,
              ),
            ),
          ),
          SimulatedPeripheral(
            id: 'C0:49:EF:00:00:03',
            systemConnected: false,
            rssi: -80,
            dsp: SimulatedDsp(legacyFirmware: true),
          ),
          SimulatedPeripheral(
            id: 'C0:49:EF:00:00:04',
            systemConnected: false,
            poweredOn: false,
            dsp: SimulatedDsp(
              initial: const DeviceStatus(
                gain: Gain.low,
                isLineOut: true,
                volume: 20,
                isMuted: true,
              ),
            ),
          ),
          SimulatedPeripheral(
            id: 'F4:4E:FD:12:34:56',
            name: 'BT05',
            systemConnected: false,
            rssi: -58,
            dsp: SimulatedDsp(modelCode: 0x7F),
          ),
          SimulatedPeripheral(
            id: 'D8:3A:DD:11:22:33',
            name: 'Mi Band 7',
            systemConnected: false,
            hasTransparentService: false,
            rssi: -71,
          ),
          SimulatedPeripheral(
            id: '5C:F3:70:AA:BB:CC',
            name: '',
            systemConnected: false,
            hasTransparentService: false,
            rssi: -88,
          ),
        ],
      );

  /// 连接、发现服务、扫描到设备各自花的时间。
  final Duration latency;

  /// 设备重启（切换工作模式之后）多久重新开机。
  final Duration restartTime;
  final Set<Timer> _restartTimers = {};

  /// 用户拒绝了蓝牙权限：查系统设备、扫描、连接都报 [BlePermissionException]。
  bool permissionDenied = false;

  /// 调用过几次 [scan]（测试用）。
  int scanCount = 0;

  BleAdapterState _adapter;
  final Map<String, _Link> _links = {};
  final _adapterController = StreamController<BleAdapterState>.broadcast();
  final _events = StreamController<BleConnectionEvent>.broadcast();
  final Set<_Scan> _scans = {};
  bool _disposed = false;

  // ---------------------------------------------------------- 模拟器控制

  void add(SimulatedPeripheral peripheral) {
    final link = _links[peripheral.id] = _Link(peripheral);
    link.restartSub = peripheral.dsp.restarts.listen((_) => _restart(peripheral.id));
    if (peripheral.poweredOn) _advertise(peripheral);
  }

  /// 设备重启：先关机（连接断开），[restartTime] 之后开机，系统蓝牙的连接状态照旧。
  void _restart(String id) {
    if (_disposed) return;
    final systemConnected = peripheral(id).systemConnected;
    powerOff(id);
    late final Timer timer;
    timer = Timer(restartTime, () {
      _restartTimers.remove(timer);
      if (!_disposed) powerOn(id, systemConnected: systemConnected);
    });
    _restartTimers.add(timer);
  }

  SimulatedPeripheral peripheral(String id) => _link(id).peripheral;

  Iterable<SimulatedPeripheral> get peripherals => _links.values.map((l) => l.peripheral);

  /// App 当前有没有连着这台设备。
  bool isConnected(String id) => _links[id]?.connected ?? false;

  /// 正在扫描。
  bool get isScanning => _scans.isNotEmpty;

  /// 设备关机或走出范围：连接断开。
  void powerOff(String id) {
    final link = _link(id);
    link.peripheral
      ..poweredOn = false
      ..systemConnected = false;
    _drop(link);
  }

  /// 设备开机。[systemConnected] 为 true 表示用户同时在系统蓝牙设置里连上了它。
  void powerOn(String id, {bool systemConnected = false}) {
    final link = _link(id);
    link.peripheral
      ..poweredOn = true
      ..systemConnected = systemConnected;
    _advertise(link.peripheral);
  }

  void setAdapterState(BleAdapterState state) {
    if (state == _adapter) return;
    _adapter = state;
    if (state != BleAdapterState.on) {
      for (final link in _links.values) {
        _drop(link);
      }
      for (final scan in _scans.toList()) {
        scan.finish();
      }
    }
    if (!_adapterController.isClosed) _adapterController.add(state);
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final t in _restartTimers) {
      t.cancel();
    }
    _restartTimers.clear();
    for (final scan in _scans.toList()) {
      scan.finish();
    }
    for (final link in _links.values) {
      await link.dspSub?.cancel();
      await link.restartSub?.cancel();
      link.peripheral.dsp.dispose();
      await link.notify.close();
    }
    await _adapterController.close();
    await _events.close();
  }

  // ---------------------------------------------------------- BleCentral

  @override
  Stream<BleAdapterState> get adapterState async* {
    yield _adapter;
    yield* _adapterController.stream;
  }

  @override
  Future<List<BleDevice>> systemDevices({required List<String> serviceUuids}) async {
    _checkUsable();
    return [
      for (final l in _links.values)
        // 系统里连着的，以及 App 自己连着的（真机上 App 连上后系统列表里也有）。
        if (l.peripheral.poweredOn && (l.peripheral.systemConnected || l.connected))
          BleDevice(id: l.peripheral.id, name: l.peripheral.name),
    ];
  }

  @override
  Stream<BleDevice> scan({required Duration timeout}) {
    late final _Scan scan;
    final controller = StreamController<BleDevice>(
      onCancel: () => scan.finish(),
    );
    scan = _Scan(controller, onFinished: (s) => _scans.remove(s));
    controller.onListen = () {
      scanCount++;
      try {
        _checkUsable();
      } on BleException catch (e) {
        controller.addError(e);
        scan.finish();
        return;
      }
      _scans.add(scan);
      scan.timeoutTimer = Timer(timeout, scan.finish);
      scan.startTimer = Timer(latency, () {
        for (final l in _links.values) {
          _report(scan, l);
        }
      });
    };
    return controller.stream;
  }

  @override
  Stream<BleConnectionEvent> get connectionEvents => _events.stream;

  @override
  Future<void> connect(String deviceId, {Duration timeout = const Duration(seconds: 15)}) async {
    _checkUsable();
    final link = _links[deviceId];
    await Future<void>.delayed(latency);
    if (link == null || !link.peripheral.poweredOn || _adapter != BleAdapterState.on) {
      throw const BleException('连接超时');
    }
    if (link.connected) return;
    link.connected = true;
    final dsp = link.peripheral.dsp..reconnect();
    link.dspSub = dsp.incoming.listen((bytes) {
      if (link.notifyOn && !link.notify.isClosed) link.notify.add(bytes);
    });
    _emit(BleConnectionEvent(deviceId, BleConnectionState.connected));
  }

  @override
  Future<void> disconnect(String deviceId) async {
    final link = _links[deviceId];
    if (link != null) _drop(link);
  }

  @override
  Future<void> discoverServices(String deviceId) async {
    await Future<void>.delayed(latency);
    if (!_link(deviceId).connected) throw const BleDisconnectedException();
  }

  @override
  Stream<Uint8List> notifications(String deviceId, String serviceUuid, String characteristicUuid) =>
      _channel(deviceId).notify.stream;

  @override
  Future<void> setNotify(
    String deviceId,
    String serviceUuid,
    String characteristicUuid, {
    required bool enabled,
  }) async {
    _channel(deviceId).notifyOn = enabled;
  }

  @override
  Future<void> writeWithoutResponse(
    String deviceId,
    String serviceUuid,
    String characteristicUuid,
    Uint8List data,
  ) async {
    await _channel(deviceId).peripheral.dsp.write(data);
  }

  // ---------------------------------------------------------- 内部

  _Link _link(String id) => _links[id] ?? (throw ArgumentError.value(id, 'id', '没有这台模拟设备'));

  /// 已连接、带透传服务的设备的收发通道。
  _Link _channel(String id) {
    final link = _link(id);
    if (!link.connected) throw const BleDisconnectedException();
    if (!link.peripheral.hasTransparentService) throw const BleServiceNotFoundException();
    return link;
  }

  void _checkUsable() {
    if (permissionDenied) throw const BlePermissionException();
    if (_adapter != BleAdapterState.on) throw const BleException('蓝牙没有打开');
  }

  void _drop(_Link link) {
    if (!link.connected) return;
    link.connected = false;
    link.notifyOn = false;
    unawaited(link.dspSub?.cancel());
    link.dspSub = null;
    unawaited(link.peripheral.dsp.disconnect());
    _emit(BleConnectionEvent(link.peripheral.id, BleConnectionState.disconnected));
    // 断开后设备重新开始广播。
    if (link.peripheral.poweredOn) _advertise(link.peripheral);
  }

  void _advertise(SimulatedPeripheral p) {
    final link = _links[p.id];
    if (link == null) return;
    for (final scan in _scans) {
      _report(scan, link);
    }
  }

  /// 开着机、没被系统或 App 连上的设备才在广播。
  void _report(_Scan scan, _Link link) {
    final p = link.peripheral;
    if (!p.poweredOn || p.systemConnected || link.connected) return;
    scan.report(BleDevice(id: p.id, name: p.name, rssi: p.rssi));
  }

  void _emit(BleConnectionEvent event) {
    if (!_disposed && !_events.isClosed) _events.add(event);
  }
}

class _Link {
  _Link(this.peripheral);

  final SimulatedPeripheral peripheral;
  final notify = StreamController<Uint8List>.broadcast();
  StreamSubscription<Uint8List>? dspSub;
  StreamSubscription<void>? restartSub;
  bool connected = false;
  bool notifyOn = false;
}

class _Scan {
  _Scan(this._controller, {required this.onFinished});

  final StreamController<BleDevice> _controller;
  final void Function(_Scan) onFinished;
  final Set<String> _seen = {};
  Timer? startTimer;
  Timer? timeoutTimer;
  bool _finished = false;

  void report(BleDevice device) {
    if (_finished || !_seen.add(device.id)) return;
    _controller.add(device);
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    startTimer?.cancel();
    timeoutTimer?.cancel();
    onFinished(this);
    if (!_controller.isClosed) _controller.close();
  }
}

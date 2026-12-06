import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_central.dart';
import '../ble/ble_protocol_transport.dart';
import '../ble/ble_uuids.dart';
import '../models/device.dart';
import '../models/device_state.dart';
import '../models/gain.dart';
import '../models/output_mode.dart';
import '../models/work_mode.dart';
import '../protocol/messages.dart';
import '../protocol/protocol_client.dart';
import '../protocol/protocol_constants.dart';
import '../protocol/volume_scale.dart';
import 'device_history_store.dart';
import 'device_name_store.dart';
import 'device_service.dart';

/// 真正的设备 Service：BLE 透传 + 控制协议（协议第 8 节的流程）。
///
/// **找设备（D-01、#74）**，一轮的顺序：
/// 1. 查系统已连接、带透传服务的设备，只要蓝牙名称是 FORMS 的（或以前确认过的）
/// 2. 当前设备不在线时，后台扫描名称为 FORMS 的设备，到 [scanTimeout] 停止；全程没有扫描页
/// 3. 找到的设备逐台连接并握手：GET_DEVICE_INFO 确认型号，再 GET_STATE 读状态（C-01）
///    - 型号不对、没有透传服务：不是我方设备，不显示，这次运行期间不再尝试（N-06）
///    - GET_DEVICE_INFO 没应答 / 协议版本不支持：显示为“需要升级固件”（D-08）。设备没有固件版本号，不按版本判断
///
/// App 在前台时每 [retryInterval] 再找一轮，所以设备连上后不用手动刷新（D-02），
/// 断开后重新连上也能自动恢复控制（N-03）；[suspend] 之后停止，[refresh] 恢复。
///
/// **状态**：设备断开立即标为离线（D-02），离线设备保留在列表里（D-04、D-05）；
/// 确认过的设备写入 [DeviceHistoryStore]，下次启动时作为离线设备显示（D-06）。
///
/// **控制（C-02 ~ C-06）**：指令成功后用应答里的值更新状态；2 秒没应答或设备拒绝时
/// 把设备当前值重新推给界面，再抛 [DeviceCommandException]。设备上的操作和低电量变化（NOTIFY_STATE）随时更新状态。
/// 增益旋钮的 L/M/H/LO 四档按 C-02 的规则拆成 SET_LO_MODE / SET_GAIN（[setOutputMode]）。
/// 音量在这里换算：界面 0–100 ↔ 硬件 0–64（`volume_scale.dart`）。
class BleDeviceService implements DeviceService {
  BleDeviceService({
    required BleCentral central,
    DeviceHistoryStore? history,
    DeviceNameStore? names,
    DateTime Function()? clock,
    BleServiceIds? ids,
    this.deviceName = Protocol.deviceName,
    this.scanTimeout = const Duration(seconds: 10),
    this.retryInterval = const Duration(seconds: 2),
    this.commandTimeout = Protocol.responseTimeout,
    this.connectTimeout = const Duration(seconds: 15),
  })  : _central = central,
        _history = history ?? InMemoryDeviceHistoryStore(),
        _names = names ?? InMemoryDeviceNameStore(),
        _clock = clock ?? DateTime.now,
        _ids = ids ?? BleServiceIds.transparent {
    ready = _restore();
    _connectionSub = _central.connectionEvents.listen(_onConnectionEvent);
    _adapterSub = _central.adapterState.listen(_onAdapterState);
  }

  final BleCentral _central;
  final DeviceHistoryStore _history;
  final DeviceNameStore _names;
  final DateTime Function() _clock;
  final BleServiceIds _ids;

  /// 我方设备的蓝牙名称（比较时不区分大小写）。
  final String deviceName;

  /// 一次后台扫描最长多久（#74）。
  final Duration scanTimeout;

  /// 一轮找完之后隔多久再找下一轮。
  final Duration retryInterval;

  /// 指令多久没应答算失败（C-06：2 秒）。
  final Duration commandTimeout;
  final Duration connectTimeout;

  /// 启动时读取历史设备和本地名称完成。
  late final Future<void> ready;

  /// 按加入顺序：历史设备最近使用的在前，新发现的在后。
  final Map<String, _Entry> _entries = {};
  final Map<String, DateTime> _lastUsed = {};
  final Map<String, String> _localNames = {};
  String? _currentId;

  /// 正在连接、握手的设备。
  final Set<String> _attaching = {};

  /// 确认不是我方设备的（型号不对、没有透传服务）。
  final Set<String> _notOurs = {};

  BluetoothStatus _bluetooth = BluetoothStatus.ready;
  bool _adapterOn = false;
  bool _active = true;
  bool _disposed = false;

  Future<void>? _discovering;
  Timer? _retryTimer;
  StreamSubscription<BleDevice>? _scanSub;
  Completer<void>? _scanDone;

  /// 正在补读状态的设备（指令超时后）。
  final Set<String> _resyncing = {};

  late final StreamSubscription<BleConnectionEvent> _connectionSub;
  late final StreamSubscription<BleAdapterState> _adapterSub;

  final _devicesController = StreamController<List<Device>>.broadcast();
  final _currentController = StreamController<Device?>.broadcast();
  final _stateController = StreamController<DeviceState>.broadcast();
  final _bluetoothController = StreamController<BluetoothStatus>.broadcast();

  // ---------------------------------------------------------------- 快照和流

  @override
  List<Device> get devices => List.unmodifiable(_entries.values.map((e) => e.device));

  @override
  Device? get currentDevice => _entries[_currentId]?.device;

  @override
  DeviceState get state => _entries[_currentId]?.state ?? const DeviceState.initial();

  @override
  BluetoothStatus get bluetoothStatus => _bluetooth;

  @override
  Stream<List<Device>> get devicesStream => _devicesController.stream;

  @override
  Stream<Device?> get currentDeviceStream => _currentController.stream;

  @override
  Stream<DeviceState> get stateStream => _stateController.stream;

  @override
  Stream<BluetoothStatus> get bluetoothStatusStream => _bluetoothController.stream;

  /// 设备信息（协议版本、型号）；没握手成功过的设备为 null。给 U-06 用。
  DeviceInfo? deviceInfoOf(String deviceId) => _entries[deviceId]?.info;

  // ---------------------------------------------------------------- 找设备

  @override
  Future<void> refresh() {
    _active = true;
    return _kick();
  }

  @override
  void suspend() {
    _active = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stopScan();
  }

  /// 开始一轮查找；已经在找就等那一轮。
  Future<void> _kick() {
    _retryTimer?.cancel();
    _retryTimer = null;
    return _discovering ??= _discover().whenComplete(() {
      _discovering = null;
      _scheduleRetry();
    });
  }

  void _scheduleRetry() {
    if (!_canDiscover || _retryTimer != null) return;
    _retryTimer = Timer(retryInterval, () {
      _retryTimer = null;
      unawaited(_kick());
    });
  }

  /// 没权限时不自动重试（每试一次系统都会再弹一次权限请求），等用户回到 App 时由 [refresh] 再试。
  bool get _canDiscover =>
      !_disposed && _active && _adapterOn && _bluetooth != BluetoothStatus.unauthorized;

  Future<void> _discover() async {
    try {
      await _discoverOnce();
    } catch (e, st) {
      // 一轮出错不影响下一轮。
      debugPrint('查找设备出错：$e\n$st');
    }
  }

  Future<void> _discoverOnce() async {
    await ready;
    if (_disposed || !_active || !_adapterOn) return;

    // 1. 系统已连接的设备。
    List<BleDevice> system;
    try {
      system = await _central.systemDevices(serviceUuids: [_ids.service]);
      _setBluetooth(BluetoothStatus.ready);
    } on BlePermissionException {
      _setBluetooth(BluetoothStatus.unauthorized);
      return;
    } on BleException catch (e) {
      debugPrint('查询系统已连接设备失败：$e');
      system = const [];
    }
    await Future.wait(system.where(_isCandidate).map(_attach));

    // 2. 当前设备还不在线：后台扫描（#74）。
    if (_disposed || !_active || !_adapterOn) return;
    if (!(currentDevice?.isOnline ?? false)) await _scan();
  }

  Future<void> _scan() async {
    final done = Completer<void>();
    final attaching = <Future<void>>[];
    _scanDone = done;
    _scanSub = _central.scan(name: deviceName, timeout: scanTimeout).listen(
      (device) {
        if (_isCandidate(device)) attaching.add(_attach(device));
      },
      onError: (Object e) {
        if (e is BlePermissionException) {
          _setBluetooth(BluetoothStatus.unauthorized);
        } else {
          debugPrint('扫描失败：$e');
        }
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    await done.future;
    _scanSub = null;
    _scanDone = null;
    await Future.wait(attaching);
  }

  void _stopScan() {
    unawaited(_scanSub?.cancel());
    _scanSub = null;
    final done = _scanDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// 值得去连接、握手的设备：名称是 FORMS（或以前确认过），还没在线，也没被排除。
  bool _isCandidate(BleDevice d) {
    if (_notOurs.contains(d.id) || _attaching.contains(d.id)) return false;
    final known = _entries[d.id];
    if (known != null && known.device.isOnline) return false;
    return known != null || d.name.trim().toUpperCase() == deviceName.toUpperCase();
  }

  /// 连接并握手（协议第 8 节第 1–4 步）。失败的设备留到下一轮再试。
  Future<void> _attach(BleDevice found) async {
    if (!_attaching.add(found.id)) return;
    BleProtocolTransport? transport;
    ProtocolClient? client;
    var keep = false;
    try {
      transport = await BleProtocolTransport.open(
        _central,
        found.id,
        ids: _ids,
        connectTimeout: connectTimeout,
      );
      client = ProtocolClient(transport, timeout: commandTimeout);
      final result = await client.handshake();
      if (_disposed || !transport.isConnected) return;
      switch (result) {
        case HandshakeOk(:final info, :final status):
          _goOnline(found, transport, client: client, info: info, status: status);
          keep = true;
        case HandshakeNeedsFirmwareUpdate():
          // 不能控制的设备用不上协议客户端，只留着连接，好知道它什么时候断开。
          unawaited(client.close());
          client = null;
          _goOnline(found, transport, problem: DeviceProblem.firmwareUpdateRequired);
          keep = true;
        case HandshakeNeedsAppUpdate(:final info):
          unawaited(client.close());
          client = null;
          _goOnline(found, transport, info: info, problem: DeviceProblem.appUpdateRequired);
          keep = true;
        case HandshakeNotOurDevice():
          _notOurs.add(found.id);
      }
    } on BleServiceNotFoundException {
      _notOurs.add(found.id);
    } on BlePermissionException {
      _setBluetooth(BluetoothStatus.unauthorized);
    } on BleException catch (e) {
      debugPrint('连接 ${found.id} 失败：$e');
    } on ProtocolException catch (e) {
      // 握手中途断开、GET_STATE 超时等：下一轮再试。
      debugPrint('握手 ${found.id} 失败：$e');
    } catch (e, st) {
      debugPrint('连接 ${found.id} 时出错：$e\n$st');
    } finally {
      _attaching.remove(found.id);
      if (!keep) {
        await client?.close();
        await transport?.close();
      }
    }
  }

  void _goOnline(
    BleDevice found,
    BleProtocolTransport transport, {
    ProtocolClient? client,
    DeviceInfo? info,
    DeviceStatus? status,
    DeviceProblem? problem,
  }) {
    final id = found.id;
    final previous = _entries[id];
    final entry = previous ?? _Entry(Device(id: id, name: found.name, isOnline: false));
    _entries[id] = entry;

    entry
      ..device = Device(
        id: id,
        // 系统查不到名称时沿用以前记下的。
        name: previous != null && !_hasName(found) ? previous.device.name : found.name,
        isOnline: true,
        localName: _localNames[id],
        problem: problem,
      )
      ..transport = transport
      ..client = client
      ..info = info ?? entry.info
      ..confirmed = entry.confirmed || problem == null;
    if (status != null) entry.state = _toUiState(status, previous: entry.state);
    entry.notifySub = client?.notifications.listen((n) => _onNotification(id, n));

    _currentId ??= id;
    _emitDevices();
    if (id == _currentId) {
      _emitCurrent();
      _stateController.add(state);
    }
    // 只有确认是我方设备才记进历史（协议第 8 节第 3 步）。
    if (problem == null) unawaited(_record(id, touch: id == _currentId));
  }

  bool _hasName(BleDevice d) => d.name.trim().toUpperCase() == deviceName.toUpperCase();

  // ---------------------------------------------------------------- 连接和蓝牙状态

  void _onConnectionEvent(BleConnectionEvent event) {
    if (event.state != BleConnectionState.disconnected) return;
    // 马上再找一轮：设备只是重启的话很快能连回来。
    if (_goOffline(event.deviceId) && _canDiscover) unawaited(_kick());
  }

  /// 把在线的设备标为离线；本来就不在线时返回 false。
  bool _goOffline(String id) {
    final entry = _entries[id];
    if (entry == null || !entry.device.isOnline) return false;
    unawaited(entry.notifySub?.cancel());
    unawaited(entry.client?.close());
    unawaited(entry.transport?.close());
    entry
      ..notifySub = null
      ..client = null
      ..transport = null;

    if (entry.confirmed) {
      entry.device = entry.device.copyWith(isOnline: false, problem: () => null);
    } else {
      // 没确认过的设备（只见过“需要升级固件”）不留在列表里。
      _entries.remove(id);
      if (_currentId == id) _currentId = _entries.isEmpty ? null : _entries.keys.first;
    }
    _emitDevices();
    if (id == _currentId || !entry.confirmed) {
      _emitCurrent();
      if (!_disposed) _stateController.add(state);
    }
    return true;
  }

  void _onAdapterState(BleAdapterState adapter) {
    if (_disposed) return;
    switch (adapter) {
      case BleAdapterState.on:
        _adapterOn = true;
        _setBluetooth(BluetoothStatus.ready);
        if (_active) unawaited(_kick());
      case BleAdapterState.off:
        _adapterDown(BluetoothStatus.off);
      case BleAdapterState.unauthorized:
        _adapterDown(BluetoothStatus.unauthorized);
      case BleAdapterState.unavailable:
        _adapterDown(BluetoothStatus.unsupported);
      case BleAdapterState.unknown || BleAdapterState.turningOn || BleAdapterState.turningOff:
        break; // 过渡状态：等下一个确定的状态
    }
  }

  void _adapterDown(BluetoothStatus status) {
    _adapterOn = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stopScan();
    for (final id in _entries.keys.toList()) {
      _goOffline(id);
    }
    _setBluetooth(status);
  }

  void _setBluetooth(BluetoothStatus status) {
    if (status == _bluetooth || _disposed) return;
    _bluetooth = status;
    _bluetoothController.add(status);
  }

  // ---------------------------------------------------------------- 切换设备

  @override
  Future<void> selectDevice(String deviceId) async {
    final entry = _entries[deviceId];
    if (entry == null) throw ArgumentError.value(deviceId, 'deviceId', '未知设备');
    _currentId = deviceId;
    _emitCurrent();
    _stateController.add(state);
    if (!entry.device.canControl) return;
    unawaited(_record(deviceId, touch: true));
    // C-01：切换到在线设备时重新读一次状态。读不到就先用上次的。
    await _readState(deviceId);
  }

  Future<void> _readState(String id) async {
    final client = _entries[id]?.client;
    if (client == null || !_resyncing.add(id)) return;
    try {
      final status = await client.getState();
      _applyStatus(id, status);
    } on ProtocolException catch (e) {
      debugPrint('读取 $id 的状态失败：$e');
    } on BleException catch (e) {
      debugPrint('读取 $id 的状态失败：$e');
    } finally {
      _resyncing.remove(id);
    }
  }

  // ---------------------------------------------------------------- 控制

  /// C-02：转到 LO 发 SET_LO_MODE(01)；转到 L/M/H 时，LO 模式下先发 SET_LO_MODE(00)，成功后再发 SET_GAIN。
  /// 两条指令都发给调用时的那台设备；第一条失败就不发第二条。
  @override
  Future<void> setOutputMode(OutputMode mode) async {
    final id = _currentId;
    final gain = mode.gain;
    if (gain == null) return _setLoMode(true, deviceId: id);
    if (id != null && _stateOf(id).isLineOut) await _setLoMode(false, deviceId: id);
    await _command<Gain>(
      (client) => client.setGain(gain),
      (state, actual) => state.copyWith(gain: actual),
      deviceId: id,
    );
  }

  @override
  Future<void> setLoMode(bool lineOut) => _setLoMode(lineOut);

  Future<void> _setLoMode(bool lineOut, {String? deviceId}) => _command<bool>(
        (client) => client.setLoMode(lineOut),
        (state, actual) => state.copyWith(isLineOut: actual),
        deviceId: deviceId,
      );

  @override
  Future<void> setVolume(int volume) {
    final ui = volume.clamp(0, uiVolumeMax);
    return _command<int>(
      (client) => client.setVolume(uiToDevice(ui)),
      // 应答里的硬件音量和下发的一样时，界面保留用户调的值（78 → 49 → 仍是 78）。
      (state, actual) => state.copyWith(volume: uiForDeviceVolume(actual, currentUi: ui)),
      // 失败时应答里带的是设备当前的真实音量：以它为准。
      onRejected: (state, current) =>
          state.copyWith(volume: uiForDeviceVolume(current, currentUi: state.volume)),
    );
  }

  @override
  Future<void> setMuted(bool muted) => _command<bool>(
        (client) => client.setMute(muted),
        (state, actual) => state.copyWith(isMuted: actual),
      );

  @override
  Future<void> setWorkMode(WorkMode mode) => _command<WorkMode>(
        (client) => client.setWorkMode(mode),
        (state, actual) => state.copyWith(workMode: actual),
      );

  /// 给当前设备（或 [deviceId]）发一条设置指令。改的是发起调用时的那台设备，不受等待期间切换设备的影响。
  Future<void> _command<T>(
    Future<T> Function(ProtocolClient client) send,
    DeviceState Function(DeviceState state, T actual) apply, {
    DeviceState Function(DeviceState state, T current)? onRejected,
    String? deviceId,
  }) async {
    final id = deviceId ?? _currentId;
    final entry = _entries[id];
    final client = entry?.client;
    if (id == null || entry == null || client == null || !entry.device.canControl) {
      throw DeviceOfflineException(id);
    }
    try {
      final actual = await send(client);
      _setState(id, apply(_stateOf(id), actual));
    } on ProtocolStatusException catch (e) {
      // 设备拒绝执行：应答里带着设备当前的真实值（协议第 5 节），用它恢复界面。
      final current = e.current;
      _setState(
        id,
        current is T ? (onRejected ?? apply)(_stateOf(id), current) : _stateOf(id),
      );
      throw DeviceCommandException('${Cmd.name(e.cmd)} 状态码 ${e.statusCode}');
    } on ProtocolTimeoutException catch (e) {
      // 2 秒没应答（C-06）：先恢复成已知的值，再补读一次（设备可能其实已经执行了）。
      _setState(id, _stateOf(id));
      unawaited(_readState(id));
      throw DeviceCommandException('${Cmd.name(e.cmd)} 超时');
    } on ProtocolFormatException catch (e) {
      _setState(id, _stateOf(id));
      throw DeviceCommandException(e.message);
    } on ProtocolClosedException {
      // 指令还没应答设备就断开了：界面会变成离线。
      throw DeviceOfflineException(id);
    } on BleException {
      throw DeviceOfflineException(id);
    }
  }

  void _onNotification(String id, DeviceNotification notification) {
    switch (notification) {
      case StateChanged(:final status):
        _applyStatus(id, status);
    }
  }

  void _applyStatus(String id, DeviceStatus status) {
    final entry = _entries[id];
    if (entry == null || _disposed) return;
    _setState(id, _toUiState(status, previous: entry.state));
  }

  /// 协议里的状态 → 界面状态。音量换算后和界面当前值对应同一个硬件音量时，保留界面的值。
  static DeviceState _toUiState(DeviceStatus status, {DeviceState? previous}) => DeviceState(
        gain: status.gain,
        isLineOut: status.isLineOut,
        volume: uiForDeviceVolume(
          status.volume,
          currentUi: previous?.volume ?? deviceToUi(status.volume),
        ),
        isMuted: status.isMuted,
        workMode: status.workMode,
        isLowBattery: status.isLowBattery,
      );

  DeviceState _stateOf(String id) => _entries[id]?.state ?? const DeviceState.initial();

  void _setState(String id, DeviceState next) {
    final entry = _entries[id];
    if (entry == null || _disposed) return;
    entry.state = next;
    if (id == _currentId) _stateController.add(next);
  }

  // ---------------------------------------------------------------- 名称和历史

  @override
  Future<void> renameDevice(String deviceId, String? localName) async {
    final entry = _entries[deviceId];
    if (entry == null) throw ArgumentError.value(deviceId, 'deviceId', '未知设备');
    final trimmed = localName?.trim();
    final value = trimmed == null || trimmed.isEmpty ? null : trimmed;
    if (value == null) {
      _localNames.remove(deviceId);
    } else {
      _localNames[deviceId] = value;
    }
    entry.device = entry.device.copyWith(localName: () => value);
    _emitDevices();
    if (deviceId == _currentId) _emitCurrent();
    await _names.save(deviceId, value);
  }

  /// 启动时：历史设备作为离线设备显示，最近使用的那台是当前设备（D-04、D-06）。
  Future<void> _restore() async {
    final entries = await _history.load();
    final names = await _names.load();
    if (_disposed) return;
    _localNames.addAll(names);
    for (final e in entries) {
      _lastUsed[e.deviceId] = e.lastUsedAt;
      // 读历史期间已经连上的设备不要盖掉。
      _entries.putIfAbsent(
        e.deviceId,
        () => _Entry(
          Device(id: e.deviceId, name: e.name, isOnline: false, localName: names[e.deviceId]),
        )..confirmed = true,
      );
    }
    if (_entries.isEmpty) return;
    _currentId ??= _entries.keys.first;
    _emitDevices();
    _emitCurrent();
  }

  /// 写入历史。[touch] 为 true 时把最后使用时间更新为现在，否则保留原来的时间。
  Future<void> _record(String id, {required bool touch}) async {
    final device = _entries[id]?.device;
    if (device == null) return;
    final at = touch ? _clock() : (_lastUsed[id] ?? _clock());
    _lastUsed[id] = at;
    try {
      await _history.upsert(DeviceHistoryEntry(deviceId: id, name: device.name, lastUsedAt: at));
    } catch (e) {
      debugPrint('保存历史设备失败：$e');
    }
  }

  void _emitDevices() {
    if (!_disposed) _devicesController.add(devices);
  }

  void _emitCurrent() {
    if (!_disposed) _currentController.add(currentDevice);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _retryTimer?.cancel();
    _stopScan();
    unawaited(_connectionSub.cancel());
    unawaited(_adapterSub.cancel());
    for (final entry in _entries.values) {
      unawaited(entry.notifySub?.cancel());
      unawaited(entry.client?.close());
      unawaited(entry.transport?.close());
    }
    _devicesController.close();
    _currentController.close();
    _stateController.close();
    _bluetoothController.close();
  }
}

class _Entry {
  _Entry(this.device);

  Device device;

  /// 最近一次已知的状态；从没读到过为 null。
  DeviceState? state;
  DeviceInfo? info;

  /// 握手成功过（确认是我方设备），或来自历史记录。
  bool confirmed = false;

  BleProtocolTransport? transport;
  ProtocolClient? client;
  StreamSubscription<DeviceNotification>? notifySub;
}

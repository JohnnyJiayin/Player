import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_central.dart';
import '../ble/ble_protocol_transport.dart';
import '../ble/ble_uuids.dart';
import '../models/device.dart';
import '../models/device_state.dart';
import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/nearby_device.dart';
import '../models/work_mode.dart';
import '../protocol/ble_log.dart';
import '../protocol/frame.dart';
import '../protocol/messages.dart';
import '../protocol/protocol_client.dart';
import '../protocol/protocol_constants.dart';
import '../protocol/volume_scale.dart';
import 'device_history_store.dart';
import 'device_name_store.dart';
import 'device_service.dart';

/// 真正的设备 Service：BLE 透传 + 控制协议（协议第 8 节的流程）。
///
/// **找设备（D-01、#74）**：App 自己扫描 BLE 并连接，用户不用去系统设置里操作。
/// 播放器在系统蓝牙设置里连的是传统蓝牙（音频），控制用的 BLE 透传系统不会替我们连。一轮的顺序：
/// 1. 快速通道：查系统里已经连着的 BLE 设备（比如 App 之前连上、还没断开的），只要蓝牙名称是 FORMS 的（或以前确认过的）
/// 2. 后台扫描名称为 FORMS 的 BLE 广播，到 [scanTimeout] 停止；全程没有扫描页。
///    当前设备不在线时每轮都扫；在线时只在 [refresh]（启动、回到前台、打开设备列表）时扫一轮，找附近别的设备
///    扫描报的是附近所有 BLE 设备，这里只连名称是 FORMS 的，以及以前添加过的（按设备标识认，名称不限）
/// 3. 找到的设备逐台连接并握手：GET_DEVICE_INFO 确认型号，再 GET_STATE 读状态（C-01）
///    - 型号不对、没有透传服务：不是我方设备，不显示，这次运行期间不再尝试（N-06）
///    - GET_DEVICE_INFO 没应答、协议版本不支持、应答不对：检验不通过，当作不是 Forms，断开蓝牙，
///      提示“请连接 Forms”（[notFormsDevices]，每台只提示一次），下一轮再试；不提示升级固件（2026-12-10 硬件方）
///    - 型号不对、没有透传服务：同样提示“请连接 Forms”，这次运行期间不再尝试
///    - GET_STATE 失败：断开，下一轮再试，不提示
///    - 协议版本比 App 新：显示为“需要更新 App”
///
/// **添加设备**：[scanNearby] 列出附近所有 BLE 设备，用户选一台后 [addDevice] 连接并握手。
/// 名称不是 FORMS 的设备（比如模块的 BLE 广播名和传统蓝牙名不一样）也能这样加进来，之后自动重连。
///
/// App 在前台时每 [retryInterval] 再找一轮，所以设备连上后不用手动刷新（D-02），
/// 断开后重新连上也能自动恢复控制（N-03）；[suspend] 之后停止，[refresh] 恢复。
///
/// **状态**：设备断开立即标为离线（D-02），离线设备保留在列表里（D-04、D-05）；
/// 确认过的设备写入 [DeviceHistoryStore]，下次启动时作为离线设备显示（D-06）。
///
/// **控制（C-02 ~ C-06）**：指令成功后用应答里的值更新状态；2 秒没应答或设备拒绝时
/// 把设备当前值重新推给界面，再抛 [DeviceCommandException]。设备上的操作和低电量变化（NOTIFY_STATE）随时更新状态。
/// 例外：切换工作模式（[setWorkMode]）设备会重启，不等应答，先按下发的值显示，再以重连或 10 秒后补读到的为准。
/// 增益旋钮 L/M/H 发 SET_GAIN（[setGain]），旋钮下方的 LO 开关发 SET_LO_MODE（[setLoMode]）。
/// 音量在这里换算：界面 0–100 ↔ 硬件 0–64（`volume_scale.dart`）。
class BleDeviceService implements DeviceService, BleDebugCommands {
  BleDeviceService({
    required BleCentral central,
    DeviceHistoryStore? history,
    DeviceNameStore? names,
    DateTime Function()? clock,
    BleServiceIds? ids,
    this.deviceName = Protocol.deviceName,
    this.scanTimeout = const Duration(seconds: 10),
    this.nearbyScanTimeout = const Duration(seconds: 15),
    this.retryInterval = const Duration(seconds: 2),
    this.commandTimeout = Protocol.responseTimeout,
    this.connectTimeout = const Duration(seconds: 15),
    this.workModeConfirmDelay = const Duration(seconds: 10),
    this.noAck = false,
    BleLog? log,
  })  : _central = central,
        _bleLog = log ?? BleLog.shared,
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

  /// 联调日志（`BLE_LOG=true` 时才有）。
  final BleLog? _bleLog;

  /// 我方设备的蓝牙名称（比较时不区分大小写）。
  final String deviceName;

  /// 一次后台扫描最长多久（#74）。
  final Duration scanTimeout;

  /// “添加设备”页一次扫描多久。
  final Duration nearbyScanTimeout;

  /// 一轮找完之后隔多久再找下一轮。
  final Duration retryInterval;

  /// 指令多久没应答算失败（C-06：2 秒）。
  final Duration commandTimeout;
  final Duration connectTimeout;

  /// 切换工作模式后，蓝牙一直没断开的话，等多久补读一次 GET_STATE 确认（等设备重启完，见 [setWorkMode]）。
  final Duration workModeConfirmDelay;
  final Map<String, Timer> _workModeConfirm = {};

  /// 免应答模式（临时，`--dart-define=NO_ACK=true`）：现在的样机固件不回应答，联调用。
  ///
  /// - 不握手：蓝牙名称是 FORMS、有透传服务就当作我方设备，连上即可控制
  /// - 设置指令只发不等应答，界面直接按用户操作的值显示（见 [ProtocolClient.noAck]）
  /// - 不读 GET_STATE：界面先显示上次已知的状态（没有就是默认值），和设备实际状态可能不一致
  /// - 设备上的按键（NOTIFY_STATE）照常更新界面
  ///
  /// 固件加上应答后不再需要；默认关闭。
  final bool noAck;

  /// 启动时读取历史设备和本地名称完成。
  late final Future<void> ready;

  /// 按加入顺序：历史设备最近使用的在前，新发现的在后。
  final Map<String, _Entry> _entries = {};
  final Map<String, DateTime> _lastUsed = {};
  final Map<String, String> _localNames = {};
  String? _currentId;

  /// 正在连接、握手的设备，以及那一次的结果。
  final Map<String, Future<_Attach>> _attaching = {};

  /// “添加设备”页扫描到的设备，按设备标识。[addDevice] 用它拿到名称。
  final Map<String, BleDevice> _nearby = {};

  /// 正在进行的“添加设备”扫描有几个。大于 0 时后台查找不扫描（系统同一时间只能有一个扫描）。
  int _nearbyScans = 0;

  /// 确认不是我方设备的（型号不对、没有透传服务）。
  final Set<String> _notOurs = {};

  /// 已经提示过“请连接 Forms”的设备；成功连上后移除，之后再不通过会再提示。
  final Set<String> _notFormsPrompted = {};
  final _notFormsController = StreamController<String>.broadcast();

  BluetoothStatus _bluetooth = BluetoothStatus.ready;
  bool _adapterOn = false;
  bool _active = true;
  bool _disposed = false;

  Future<void>? _discovering;

  /// 下一轮即使当前设备在线也要扫描（[refresh] 时设置）。
  bool _scanRequested = false;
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

  @override
  Stream<String> get notFormsDevices => _notFormsController.stream;

  /// 设备信息（协议版本、型号、工作模式）；没握手成功过的设备为 null。给 U-06 用（最近使用的设备型号）。
  DeviceInfo? deviceInfoOf(String deviceId) => _entries[deviceId]?.info;

  // ---------------------------------------------------------------- 找设备

  @override
  Future<void> refresh() {
    _active = true;
    _scanRequested = true;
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
    final scanRequested = _scanRequested;
    _scanRequested = false;

    // 1. 快速通道：系统里已经连着的 BLE 设备。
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

    // 2. 扫描 BLE 广播（#74）：当前设备不在线时每轮都扫，在线时只在 refresh 时扫。
    //    “添加设备”页正在扫描时不扫，那边扫完会再找一轮。
    if (_disposed || !_active || !_adapterOn || _nearbyScans > 0) return;
    if (scanRequested || !(currentDevice?.isOnline ?? false)) await _scan();
  }

  Future<void> _scan() async {
    final done = Completer<void>();
    final attaching = <Future<void>>[];
    final seen = <String>{};
    _scanDone = done;
    _scanSub = _central.scan(timeout: scanTimeout).listen(
      (device) {
        if (seen.add(device.id) && _isCandidate(device)) attaching.add(_attach(device));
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

  /// 值得自动去连接、握手的设备：名称是 FORMS（或以前添加过），还没在线，也没被排除。
  bool _isCandidate(BleDevice d) {
    if (_notOurs.contains(d.id) || _attaching.containsKey(d.id)) return false;
    final known = _entries[d.id];
    if (known != null && known.device.isOnline) return false;
    return known != null || d.name.trim().toUpperCase() == deviceName.toUpperCase();
  }

  /// 连接并握手（协议第 8 节第 1–4 步）。失败的设备留到下一轮再试。
  /// 同一台设备同时只握手一次：已经在握手时返回那一次的结果。
  ///
  /// 自动连接（[byUser] 为 false）时不是 Forms 的设备通过 [notFormsDevices] 提示一次；
  /// “添加设备”页选的由 [addDevice] 抛异常，那边自己提示。
  Future<_Attach> _attach(BleDevice found, {bool byUser = false}) {
    final running = _attaching[found.id];
    if (running != null) return running;
    final attach = _doAttach(found, byUser: byUser);
    _attaching[found.id] = attach;
    return attach.whenComplete(() => _attaching.remove(found.id));
  }

  /// 不是 Forms（型号不对、没有透传服务、检验不通过）：自动连接时马上提示一次，不等断开完成。
  void _reportNotForms(String id, {required bool byUser}) {
    if (!byUser && !_disposed && _notFormsPrompted.add(id)) _notFormsController.add(id);
  }

  Future<_Attach> _doAttach(BleDevice found, {required bool byUser}) async {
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
      _log('已连接 ${_displayName(found)}（${found.id}）');
      client = ProtocolClient(transport, timeout: commandTimeout, noAck: noAck, log: _bleLog);
      if (noAck) {
        _log('免应答模式：不握手，直接当作在线');
        if (_disposed || !transport.isConnected) return _Attach.failed;
        _goOnline(found, transport, client: client);
        keep = true;
        return _Attach.online;
      }
      final result = await client.handshake();
      if (_disposed || !transport.isConnected) return _Attach.failed;
      switch (result) {
        case HandshakeOk(:final info, :final status):
          _log('握手成功：$info，状态 $status');
          _goOnline(found, transport, client: client, info: info, status: status);
          keep = true;
        case HandshakeCheckFailed(:final cause):
          // 检验不通过：当作不是 Forms，断开（finally 里关闭），下一轮再试。
          _log('GET_DEVICE_INFO 检验不通过，断开：$cause');
          _reportNotForms(found.id, byUser: byUser);
          return _Attach.rejected;
        case HandshakeNeedsAppUpdate(:final info):
          _log('协议版本比 App 新，需要升级 App：$info');
          // 不能控制的设备用不上协议客户端，只留着连接，好知道它什么时候断开。
          unawaited(client.close());
          client = null;
          _goOnline(found, transport, info: info, problem: DeviceProblem.appUpdateRequired);
          keep = true;
        case HandshakeNotOurDevice():
          _log('型号不对，不是 Forms，断开');
          _notOurs.add(found.id);
          _reportNotForms(found.id, byUser: byUser);
          return _Attach.notOurs;
      }
      return _Attach.online;
    } on BleServiceNotFoundException {
      _log('${found.id} 没有透传服务，不是 Forms，断开');
      _notOurs.add(found.id);
      _reportNotForms(found.id, byUser: byUser);
      return _Attach.notOurs;
    } on BlePermissionException {
      _setBluetooth(BluetoothStatus.unauthorized);
    } on BleException catch (e) {
      _log('连接 ${found.id} 失败：$e');
    } on ProtocolException catch (e) {
      // GET_STATE 失败或握手中途断开：断开，下一轮再试。
      _log('握手失败，断开：$e');
    } catch (e, st) {
      _log('连接 ${found.id} 时出错：$e');
      debugPrint('$st');
    } finally {
      if (!keep) {
        await client?.close();
        await transport?.close();
      }
    }
    return _Attach.failed;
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
    _notFormsPrompted.remove(id); // 连上了：以后再检验不通过会再提示
    final previous = _entries[id];
    final entry = previous ?? _Entry(Device(id: id, name: found.name, isOnline: false));
    _entries[id] = entry;

    entry
      ..device = Device(
        id: id,
        // 这次的名称不是 FORMS（系统查不到名称、或模块广播的是别的名称）时沿用以前记下的。
        name: previous != null && !_hasName(found) ? previous.device.name : _displayName(found),
        isOnline: true,
        localName: _localNames[id],
        problem: problem,
      )
      ..transport = transport
      ..client = client
      ..info = info ?? entry.info
      ..confirmed = entry.confirmed || problem == null;
    if (status != null) {
      entry.state = _toUiState(status, previous: entry.state);
    } else if (client != null && noAck) {
      // 免应答模式读不到状态，EQ 先按出厂状态显示，好让联调时能发 SET_EQ。
      entry.state = (entry.state ?? const DeviceState.initial())
          .copyWith(eq: () => entry.state?.eq ?? EqSettings.flat);
    }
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

  /// 记进联调日志；没打开时只打印到控制台。
  void _log(String message) {
    final log = _bleLog;
    if (log != null) {
      log.add(message);
    } else {
      debugPrint(message);
    }
  }

  bool _hasName(BleDevice d) => d.name.trim().toUpperCase() == deviceName.toUpperCase();

  static String _displayName(BleDevice d) => d.name.trim().isEmpty ? '未知设备' : d.name.trim();

  // ---------------------------------------------------------------- 添加设备

  @override
  Stream<List<NearbyDevice>> scanNearby() {
    late final StreamController<List<NearbyDevice>> controller;
    StreamSubscription<BleDevice>? sub;
    final found = <String, BleDevice>{};
    var started = false;
    var finished = false;

    void finish() {
      if (!started || finished) return;
      finished = true;
      unawaited(sub?.cancel());
      _nearbyScans--;
      // 后台查找恢复扫描。
      if (_nearbyScans == 0 && _canDiscover) unawaited(_kick());
    }

    controller = StreamController<List<NearbyDevice>>(
      onListen: () {
        started = true;
        _nearbyScans++;
        _stopScan(); // 系统同一时间只能有一个扫描：先停掉后台扫描
        sub = _central.scan(timeout: nearbyScanTimeout).listen(
          (device) {
            found[device.id] = device;
            _nearby[device.id] = device;
            controller.add(_sortNearby(found.values));
          },
          onError: (Object e) {
            if (e is BlePermissionException) _setBluetooth(BluetoothStatus.unauthorized);
            controller.addError(e);
          },
          onDone: () {
            finish();
            controller.close();
          },
        );
      },
      onCancel: finish,
    );
    return controller.stream;
  }

  /// 名称是 FORMS 的在前，其次有名称的，最后没名称的；同组内信号强的在前。
  List<NearbyDevice> _sortNearby(Iterable<BleDevice> found) {
    int group(NearbyDevice d) => d.isPlayer ? 0 : (d.hasName ? 1 : 2);
    return [
      for (final d in found)
        NearbyDevice(
          id: d.id,
          name: d.name.trim(),
          rssi: d.rssi,
          isPlayer: _hasName(d),
          isAdded: _entries[d.id]?.confirmed ?? false,
        ),
    ]..sort((a, b) {
        final byGroup = group(a).compareTo(group(b));
        if (byGroup != 0) return byGroup;
        return (b.rssi ?? -999).compareTo(a.rssi ?? -999);
      });
  }

  @override
  Future<void> addDevice(String deviceId) async {
    await ready;
    final existing = _entries[deviceId];
    if (existing == null || !existing.device.isOnline) {
      // 用户自己选的：以前认定不是我方设备的也再试一次。
      _notOurs.remove(deviceId);
      final name = _nearby[deviceId]?.name ?? existing?.device.name ?? '';
      switch (await _attach(BleDevice(id: deviceId, name: name), byUser: true)) {
        case _Attach.online:
          break;
        case _Attach.notOurs:
        case _Attach.rejected:
          throw DeviceNotSupportedException(deviceId);
        case _Attach.failed:
          throw DeviceConnectException('连接或握手 $deviceId 失败');
      }
    }
    _makeCurrent(deviceId);
  }

  /// 把刚加进来的设备设为当前设备。
  void _makeCurrent(String id) {
    final entry = _entries[id];
    if (_disposed || entry == null) return;
    if (_currentId != id) {
      _currentId = id;
      _emitCurrent();
      _stateController.add(state);
    }
    if (entry.confirmed) unawaited(_record(id, touch: true));
  }

  // ---------------------------------------------------------------- 联调：手动查询

  @override
  Future<void> debugGetDeviceInfo() => _debugQuery('GET_DEVICE_INFO', (client) async {
        final info = await client.getDeviceInfo();
        final problems = [
          if (info.model == null)
            '型号 ${hex([info.modelCode])} 不是 Forms（应为 ${hex([DeviceModel.forms.code])}）',
          if (info.protocolVersion > Protocol.version)
            '协议版本 ${hex([info.protocolVersion])} 比 App 支持的 ${hex([Protocol.version])} 新',
        ];
        final detail = '协议版本 ${hex([info.protocolVersion])}，'
            '型号 ${info.model?.displayName ?? hex([info.modelCode])}，工作模式 ${info.workMode.name}';
        return problems.isEmpty ? '检验通过：$detail' : '检验不通过：${problems.join('；')}（$detail）';
      });

  @override
  Future<void> debugGetState() => _debugQuery('GET_STATE', (client) async {
        final s = await client.getState();
        return '检验通过：增益 ${s.gain.label}，音量 ${s.volume}，静音 ${s.isMuted}，'
            '工作模式 ${s.workMode.name}，LO ${s.isLineOut}，滤波器 ${s.filter.label}，低电量 ${s.isLowBattery}';
      });

  Future<void> _debugQuery(String name, Future<String> Function(ProtocolClient client) query) async {
    final client = _currentId == null ? null : _entries[_currentId]?.client;
    if (client == null || client.isClosed) {
      _log('$name：没有连上的设备，先连上 Forms');
      return;
    }
    try {
      _log('$name ${await query(client)}');
    } on ProtocolException catch (e) {
      _log('$name 检验不通过：${describeProtocolFailure(e)}');
    } on BleException catch (e) {
      _log('$name 发送失败：$e');
    }
  }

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
    _log('${entry.device.name}（$id）断开');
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
      // 没确认过的设备（只见过“需要更新 App”）不留在列表里。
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
    // C-01：切换到在线设备时重新读一次状态。读不到就先用上次的。免应答模式下读不到，不读。
    if (!noAck) await _readState(deviceId);
  }

  Future<void> _readState(String id) async {
    final client = _entries[id]?.client;
    if (client == null || !_resyncing.add(id)) return;
    try {
      final status = await client.getState();
      _applyStatus(id, status);
    } on ProtocolException catch (e) {
      _log('读取状态失败：$e');
    } on BleException catch (e) {
      _log('读取状态失败：$e');
    } finally {
      _resyncing.remove(id);
    }
  }

  // ---------------------------------------------------------------- 控制

  @override
  Future<void> setGain(Gain gain) => _command<Gain>(
        (client) => client.setGain(gain),
        (state, actual) => state.copyWith(gain: actual),
      );

  @override
  Future<void> setLoMode(bool lineOut) => _command<bool>(
        (client) => client.setLoMode(lineOut),
        (state, actual) => state.copyWith(isLineOut: actual),
      );

  @override
  Future<void> setVolume(int volume, {bool waitForReply = true}) {
    final ui = volume.clamp(0, uiVolumeMax);
    return _command<int>(
      (client) => client.setVolume(uiToDevice(ui), waitForReply: waitForReply),
      // 应答里的硬件音量和下发的一样时，界面保留用户调的值（78 → 49 → 仍是 78）。
      // 不等应答的（拖动中途）没有应答可用，不改状态：滑块跟手，以松手那条的应答为准。
      waitForReply
          ? (state, actual) => state.copyWith(volume: uiForDeviceVolume(actual, currentUi: ui))
          : null,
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

  /// 设备收到切换工作模式的指令就重启，回不了应答（2026-12-15）。所以只发不等应答，
  /// 发出去界面就按下发的值显示，之后以设备为准：
  /// - 设备重启时蓝牙断开：显示离线 → 自动重连 → 握手 GET_STATE 读到的工作模式为准
  /// - 蓝牙一直没断：等 [workModeConfirmDelay]（10 秒，设备重启完）补读一次 GET_STATE；
  ///   切成功了保持新模式，没切过去退回设备实际的模式；读不到就保持下发的值
  /// 免应答模式不读 GET_STATE，只按下发的值显示。10 秒内再次切换，重新计时。
  @override
  Future<void> setWorkMode(WorkMode mode) async {
    final id = _currentId;
    await _command<WorkMode>(
      (client) => client.setWorkMode(mode),
      (state, actual) => state.copyWith(workMode: actual),
    );
    if (noAck || id == null || _disposed) return;
    final client = _entries[id]?.client;
    _workModeConfirm.remove(id)?.cancel();
    _workModeConfirm[id] = Timer(workModeConfirmDelay, () {
      _workModeConfirm.remove(id);
      // 还是原来那条连接（蓝牙没断）才补读；断开重连过的，新连接握手时已经读过。
      if (!_disposed && client != null && identical(_entries[id]?.client, client)) {
        _log('切换工作模式 ${workModeConfirmDelay.inSeconds} 秒后蓝牙没断开，补读一次状态');
        unawaited(_readState(id));
      }
    });
  }

  @override
  Future<void> setEq(EqPoint point) => _command<EqPoint>(
        (client) => client.setEq(point),
        (state, actual) => state.copyWith(eq: () => (state.eq ?? EqSettings.flat).withPoint(actual)),
      );

  @override
  Future<void> setFilter(DigitalFilter filter) => _command<DigitalFilter>(
        (client) => client.setFilter(filter),
        (state, actual) => state.copyWith(filter: actual),
      );

  /// 给当前设备发一条设置指令。改的是发起调用时的那台设备，不受等待期间切换设备的影响。
  Future<void> _command<T>(
    Future<T> Function(ProtocolClient client) send,
    DeviceState Function(DeviceState state, T actual)? apply, {
    DeviceState Function(DeviceState state, T current)? onRejected,
  }) async {
    final id = _currentId;
    final entry = _entries[id];
    final client = entry?.client;
    if (id == null || entry == null || client == null || !entry.device.canControl) {
      throw DeviceOfflineException(id);
    }
    try {
      final actual = await send(client);
      if (apply != null) _setState(id, apply(_stateOf(id), actual));
    } on ProtocolStatusException catch (e) {
      // 设备拒绝执行：应答里带着设备当前的真实值（协议第 5 节），用它恢复界面。
      final current = e.current;
      final restore = onRejected ?? apply;
      _setState(
        id,
        current is T && restore != null ? restore(_stateOf(id), current) : _stateOf(id),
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
        filter: status.filter,
        isLowBattery: status.isLowBattery,
        // GET_STATE / NOTIFY_STATE 里的 EQ 字节目前是占位：沿用 App 记住的曲线。
        eq: previous?.eq ?? EqSettings.flat,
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
    for (final t in _workModeConfirm.values) {
      t.cancel();
    }
    _workModeConfirm.clear();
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
    _notFormsController.close();
  }
}

/// 一次连接、握手的结果。“需要更新 App”也算 [online]：设备在线，只是不能控制。
/// [notOurs]：型号不对、没有透传服务，这次运行期间不再试；[rejected]：GET_DEVICE_INFO 检验不通过，下一轮再试。
/// 两种都当作不是 Forms，已断开。
enum _Attach { online, notOurs, rejected, failed }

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

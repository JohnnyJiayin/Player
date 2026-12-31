import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/ble/ble_central.dart';
import 'package:bt_remote/ble/simulated_ble_central.dart';
import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/protocol/ble_log.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:bt_remote/services/ble_device_service.dart';
import 'package:bt_remote/services/device_history_store.dart';
import 'package:bt_remote/services/device_name_store.dart';
import 'package:bt_remote/services/device_service.dart';
import 'package:flutter_test/flutter_test.dart';

const a = 'C0:49:EF:00:00:01';
const b = 'C0:49:EF:00:00:02';

/// 测试里把各种等待缩短。
const commandTimeout = Duration(milliseconds: 150);
const scanTimeout = Duration(milliseconds: 120);
const retryInterval = Duration(milliseconds: 30);
const workModeConfirmDelay = Duration(milliseconds: 200);

/// 等到 [condition] 成立；一直不成立就失败。
Future<void> until(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail(reason ?? '等了 3 秒条件还没成立');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late SimulatedBleCentral central;
  late BleDeviceService service;
  final services = <BleDeviceService>[];

  /// Service 提示过“请连接 Forms”的设备，按先后顺序。
  final notForms = <String>[];

  BleDeviceService start({
    DeviceHistoryStore? history,
    DeviceNameStore? names,
    DateTime Function()? clock,
    bool noAck = false,
    Duration nearbyScanTimeout = scanTimeout,
    BleLog? log,
  }) {
    final s = BleDeviceService(
      central: central,
      history: history,
      names: names,
      clock: clock,
      scanTimeout: scanTimeout,
      nearbyScanTimeout: nearbyScanTimeout,
      retryInterval: retryInterval,
      commandTimeout: commandTimeout,
      workModeConfirmDelay: workModeConfirmDelay,
      noAck: noAck,
      log: log,
    );
    services.add(s);
    s.notFormsDevices.listen(notForms.add);
    return s;
  }

  SimulatedPeripheral forms(String id, {SimulatedDsp? dsp, bool systemConnected = true}) =>
      SimulatedPeripheral(id: id, dsp: dsp, systemConnected: systemConnected);

  /// 模拟器上挂好设备后启动 Service，等第一轮找完。
  Future<void> boot(List<SimulatedPeripheral> peripherals,
      {DeviceHistoryStore? history, bool noAck = false, BleLog? log}) async {
    for (final p in peripherals) {
      central.add(p);
    }
    service = start(history: history, noAck: noAck, log: log);
    await service.ready;
    await until(() => service.devices.any((d) => d.isOnline), reason: '没有设备上线');
  }

  Device device(String id) => service.devices.firstWhere((d) => d.id == id);
  SimulatedDsp dspOf(String id) => central.peripheral(id).dsp;

  setUp(() {
    notForms.clear();
    central = SimulatedBleCentral(
        latency: const Duration(milliseconds: 1), restartTime: const Duration(milliseconds: 50));
  });

  tearDown(() async {
    for (final s in services) {
      s.dispose();
    }
    services.clear();
    await central.dispose();
  });

  group('D-01 识别已连接的我方设备', () {
    test('系统已连接、名称是 FORMS、型号确认是我方：显示为在线，并读到状态（C-01）', () async {
      await boot([
        forms(a,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(gain: Gain.high, volume: 40, isMuted: true))),
      ]);

      expect(service.devices, [const Device(id: a, name: 'FORMS', isOnline: true)]);
      expect(service.currentDevice?.id, a);
      await until(() => service.state.gain == Gain.high);
      // 硬件 40 → 界面 63（除以 0.64 向上取整）。
      expect(service.state,
          const DeviceState(gain: Gain.high, volume: 63, isMuted: true, eq: EqSettings.flat));
      expect(dspOf(a).received.map((f) => f.cmd).take(2),
          [Cmd.getDeviceInfo, Cmd.getState]);
      expect(service.deviceInfoOf(a)?.model, DeviceModel.forms);
    });

    test('名称不是 FORMS 的蓝牙设备不显示，也不去连接（FFE0 是通用 UUID）', () async {
      await boot([
        forms(a),
        SimulatedPeripheral(id: b, name: 'JBL Flip'),
      ]);
      await service.refresh();

      expect(service.devices.map((d) => d.id), [a]);
      expect(central.isConnected(b), isFalse);
      expect(dspOf(b).received, isEmpty);
    });

    test('名称是 FORMS 但型号不是我方的：不显示，断开，之后不再尝试（N-06）', () async {
      await boot([
        forms(a),
        forms(b, dsp: SimulatedDsp(modelCode: 0x7F)),
      ]);
      await service.refresh();
      await until(() => !central.isConnected(b));

      expect(service.devices.map((d) => d.id), [a]);
      final asked = dspOf(b).received.length;
      await service.refresh();
      await service.refresh();
      expect(dspOf(b).received.length, asked, reason: '确认不是我方设备后不再握手');
      expect(notForms, [b], reason: '断开后提示请连接 Forms，只提示一次');
    });

    test('名称是 FORMS 但没有透传服务：不显示', () async {
      await boot([
        forms(a),
        SimulatedPeripheral(id: b, hasTransparentService: false),
      ]);
      await service.refresh();
      await until(() => !central.isConnected(b));

      expect(service.devices.map((d) => d.id), [a]);
      await until(() => notForms.isNotEmpty);
      expect(notForms, [b], reason: '提示请连接 Forms');
    });

    test('回到前台（refresh）时找到刚在系统设置里连上的设备', () async {
      service = start();
      await service.ready;
      await service.refresh();
      expect(service.devices, isEmpty);
      service.suspend(); // App 退到后台，用户去系统设置连接设备

      central.add(forms(a));
      await Future<void>.delayed(retryInterval * 3);
      expect(service.devices, isEmpty, reason: '后台不查找');

      await service.refresh(); // 回到前台
      expect(device(a).isOnline, isTrue);
      expect(service.currentDevice?.id, a);
    });

    test('在前台时设备连上，不用手动刷新也能发现（D-02）', () async {
      service = start();
      await service.ready;
      await service.refresh();
      expect(service.devices, isEmpty);

      central.add(forms(a));
      await until(() => service.currentDevice?.isOnline ?? false);
    });
  });

  group('#74 App 自动扫描 BLE 并连接（系统设置里连的是传统蓝牙，不会连 BLE）', () {
    test('快速通道：系统里已经连着的 BLE 设备不等扫描就连上；之后的定时重试不扫描', () async {
      await boot([forms(a)]);
      expect(central.scanCount, 0);
      await Future<void>.delayed(retryInterval * 4);
      expect(central.scanCount, 0);
      expect(central.isScanning, isFalse);
    });

    test('当前设备在线时，refresh（打开设备列表、回到前台）也扫一轮，找到附近别的 FORMS', () async {
      await boot([forms(a), forms(b, systemConnected: false)]);
      expect(device(a).isOnline, isTrue);
      expect(service.devices.map((d) => d.id), isNot(contains(b)));

      await service.refresh();
      expect(central.scanCount, 1);
      expect(device(b).isOnline, isTrue);
      expect(service.currentDevice?.id, a, reason: '找到别的设备不切换当前设备');
    });

    test('只在广播、系统没连：扫描到 FORMS 后自动连接并握手', () async {
      await boot([forms(a, systemConnected: false)]);

      expect(central.scanCount, greaterThan(0));
      expect(device(a).isOnline, isTrue);
      await until(() => dspOf(a).received.length >= 2);
      expect(dspOf(a).received.map((f) => f.cmd).take(2), [Cmd.getDeviceInfo, Cmd.getState]);
    });

    test('扫描只认名称 FORMS', () async {
      central.add(SimulatedPeripheral(id: b, name: 'OTHER', systemConnected: false));
      service = start();
      await service.ready;
      await service.refresh();

      expect(central.scanCount, 1);
      expect(service.devices, isEmpty);
      expect(central.isConnected(b), isFalse);
    });

    test('扫描超时：停止扫描，没有设备（界面显示未连接引导）', () async {
      service = start();
      await service.ready;
      final watch = Stopwatch()..start();
      await service.refresh();

      expect(watch.elapsed, greaterThanOrEqualTo(scanTimeout));
      expect(central.scanCount, 1);
      service.suspend();
      expect(central.isScanning, isFalse);
      expect(service.devices, isEmpty);
      expect(service.currentDevice, isNull);
    });

    test('扫描期间才开机的设备也能连上', () async {
      central.add(forms(a, systemConnected: false)..poweredOn = false);
      service = start();
      await service.ready;
      unawaited(service.refresh());
      await until(() => central.isScanning);

      central.powerOn(a);
      await until(() => service.currentDevice?.isOnline ?? false);
    });

    test('没有蓝牙权限：状态为 unauthorized，不反复重试；给了权限后回到 App 能找到', () async {
      central
        ..permissionDenied = true
        ..add(forms(a));
      service = start();
      final statuses = <BluetoothStatus>[];
      service.bluetoothStatusStream.listen(statuses.add);
      await service.ready;
      await service.refresh();

      expect(service.bluetoothStatus, BluetoothStatus.unauthorized);
      await pumpEventQueue();
      expect(statuses, [BluetoothStatus.unauthorized]);
      expect(service.devices, isEmpty);
      await Future<void>.delayed(retryInterval * 4);
      expect(central.scanCount, 0);

      central.permissionDenied = false;
      await service.refresh();
      expect(service.bluetoothStatus, BluetoothStatus.ready);
      expect(device(a).isOnline, isTrue);
    });

    test('扫描时权限被拒绝（Android 12+ 的“附近的设备”）：状态为 unauthorized', () async {
      // 查系统设备时有权限，扫描时没有。
      final s = BleDeviceService(
        central: _DenyScanCentral(central),
        scanTimeout: scanTimeout,
        retryInterval: retryInterval,
        commandTimeout: commandTimeout,
      );
      services.add(s);
      await s.ready;
      await s.refresh();
      expect(s.bluetoothStatus, BluetoothStatus.unauthorized);
    });
  });

  group('D-02 连接状态', () {
    test('设备断开：马上标为离线，仍留在列表里；重新开机后自动恢复控制（N-03）', () async {
      await boot([forms(a)]);
      final events = <bool>[];
      service.currentDeviceStream.listen((d) => events.add(d?.isOnline ?? false));
      await service.setVolume(78);

      central.powerOff(a);
      await until(() => !device(a).isOnline);
      expect(service.currentDevice, const Device(id: a, name: 'FORMS', isOnline: false));
      expect(service.state.volume, 78, reason: '离线后仍显示最后一次的状态');
      await expectLater(service.setMuted(true), throwsA(isA<DeviceOfflineException>()));

      dspOf(a).pressButtons(muted: true); // 离线期间在设备上按了静音
      central.powerOn(a);
      await until(() => device(a).isOnline);
      await until(() => service.state.isMuted);
      expect(service.state.volume, 78);
      expect(events, containsAllInOrder([false, true]));
      await service.setMuted(false);
      expect(dspOf(a).status.isMuted, isFalse);
    });

    test('蓝牙关闭：全部离线，状态为 off；再打开后自动恢复', () async {
      await boot([forms(a)]);

      central.setAdapterState(BleAdapterState.off);
      await until(() => service.bluetoothStatus == BluetoothStatus.off);
      expect(device(a).isOnline, isFalse);

      central.setAdapterState(BleAdapterState.on);
      await until(() => device(a).isOnline);
      expect(service.bluetoothStatus, BluetoothStatus.ready);
    });
  });

  group('D-04 / D-06 最近使用的设备', () {
    test('启动时没有设备在线：显示最后使用的那台，标为离线', () async {
      final history = InMemoryDeviceHistoryStore([
        DeviceHistoryEntry(deviceId: b, name: 'FORMS', lastUsedAt: DateTime(2026, 12, 1)),
        DeviceHistoryEntry(deviceId: a, name: 'FORMS', lastUsedAt: DateTime(2026, 12, 3)),
      ]);
      service = start(history: history, names: InMemoryDeviceNameStore({b: '书房'}));
      await service.ready;

      expect(service.devices.map((d) => d.id), [a, b]);
      expect(service.devices.every((d) => !d.isOnline), isTrue);
      expect(service.currentDevice?.id, a);
      expect(device(b).displayName, '书房');
    });

    test('确认过的设备写入历史；重启后作为离线设备显示', () async {
      final history = InMemoryDeviceHistoryStore();
      await boot([forms(a)], history: history);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect((await history.load()).map((e) => e.deviceId), [a]);

      service.dispose();
      central.powerOff(a);
      service = start(history: history);
      await service.ready;
      expect(service.currentDevice, const Device(id: a, name: 'FORMS', isOnline: false));
    });

    test('最后操作的是哪台，下次启动默认就显示哪台', () async {
      final history = InMemoryDeviceHistoryStore();
      var now = DateTime(2026, 12, 4, 10);
      central
        ..add(forms(a))
        ..add(forms(b));
      service = start(history: history, clock: () => now = now.add(const Duration(minutes: 1)));
      await service.ready;
      await until(() => service.devices.where((d) => d.isOnline).length == 2);
      await service.selectDevice(b);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      service.dispose();
      service = start(history: history);
      await service.ready;
      expect(service.currentDevice?.id, b);
    });
  });

  group('D-05 多设备切换', () {
    test('两台都在线：切换后读到那台的状态（C-01），指令只发给当前设备', () async {
      await boot([
        forms(a),
        forms(b,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(
                    gain: Gain.low, isLineOut: true, volume: 64, isMuted: false))),
      ]);
      await until(() => service.devices.where((d) => d.isOnline).length == 2);
      expect(service.currentDevice?.id, a);
      expect(service.state.gain, Gain.mid);

      final currents = <String?>[];
      service.currentDeviceStream.listen((d) => currents.add(d?.id));
      final before = dspOf(b).received.length;
      await service.selectDevice(b);

      expect(currents, [b]);
      expect(service.state,
          const DeviceState(
              gain: Gain.low, isLineOut: true, volume: 100, isMuted: false, eq: EqSettings.flat));
      expect(dspOf(b).received.skip(before).map((f) => f.cmd), [Cmd.getState],
          reason: '切换时重新读一次状态（EQ 在里面）');

      await service.setMuted(true);
      expect(dspOf(b).status.isMuted, isTrue);
      expect(dspOf(a).status.isMuted, isFalse);
    });

    test('可以切到离线的历史设备：显示离线，不能控制', () async {
      final history = InMemoryDeviceHistoryStore([
        DeviceHistoryEntry(deviceId: b, name: 'FORMS', lastUsedAt: DateTime(2026, 12, 1)),
      ]);
      await boot([forms(a)], history: history);
      expect(service.devices.map((d) => (d.id, d.isOnline)), [(b, false), (a, true)]);

      await service.selectDevice(a);
      expect(service.currentDevice?.isOnline, isTrue);
      await service.selectDevice(b);
      expect(service.currentDevice?.isOnline, isFalse);
      await expectLater(service.setGain(Gain.low), throwsA(isA<DeviceOfflineException>()));
      await expectLater(service.selectDevice('nope'), throwsArgumentError);
    });
  });

  group('握手检验不通过：当作不是 Forms，断开蓝牙，提示请连接 Forms；不提示升级固件（2026-12-10 硬件方）', () {
    /// 启动后等 App 对 [id] 发过 [times] 次 GET_DEVICE_INFO（每次检验不通过都断开、下一轮重试）。
    Future<void> bootFailing(SimulatedPeripheral p, {DeviceHistoryStore? history, int times = 2}) async {
      central.add(p);
      service = start(history: history);
      await service.ready;
      await until(
          () => dspOf(p.id).received.where((f) => f.cmd == Cmd.getDeviceInfo).length >= times,
          reason: '断开后应该重试');
    }

    test('GET_DEVICE_INFO 没应答：断开蓝牙，不显示、不能控制、不记入历史；稍后重试', () async {
      final history = InMemoryDeviceHistoryStore();
      await bootFailing(forms(a, dsp: SimulatedDsp(legacyFirmware: true)), history: history);
      expect(service.devices, isEmpty);
      expect(service.currentDevice, isNull);
      expect(dspOf(a).received.map((f) => f.cmd).toSet(), {Cmd.getDeviceInfo},
          reason: '检验不通过，不发 GET_STATE');
      await expectLater(service.setVolume(10), throwsA(isA<DeviceOfflineException>()));
      expect(await history.load(), isEmpty);
      expect(notForms, [a], reason: '重试了好几次，只提示一次');
    });

    test('检验不通过后断开蓝牙连接', () async {
      await bootFailing(forms(a, dsp: SimulatedDsp(legacyFirmware: true)), times: 1);
      await until(() => !central.isConnected(a), reason: '没有断开');
      expect(service.devices, isEmpty);
    });

    test('设备不认 App 的协议版本（回状态码 05）：同样断开，不显示，提示请连接 Forms', () async {
      await bootFailing(forms(a, dsp: SimulatedDsp(protocolVersion: 0x02)));
      expect(service.devices, isEmpty);
      expect(notForms, [a]);
    });

    test('一次没应答提示过，之后连上了；再检验不通过时会再提示一次', () async {
      final dsp = SimulatedDsp()..dropReplies(); // 第一次 GET_DEVICE_INFO 的应答丢了
      await bootFailing(forms(a, dsp: dsp), times: 1);
      await until(() => service.devices.any((d) => d.id == a && d.isOnline), reason: '下一轮连上');
      expect(notForms, [a]);

      central.powerOff(a);
      await until(() => !service.devices.any((d) => d.id == a && d.isOnline));
      dsp.dropReplies(times: 1000); // 之后都不应答
      central.powerOn(a, systemConnected: true);
      await until(() => notForms.length == 2, reason: '连上过之后再不通过要再提示');
      expect(notForms, [a, a]);
    });

    test('设备的协议版本比 App 新：提示更新 App，不能控制', () async {
      await boot([forms(a, dsp: SimulatedDsp(reportedProtocolVersion: 0x02))]);
      expect(device(a).problem, DeviceProblem.appUpdateRequired);
      expect(device(a).isOnline, isTrue);
      await expectLater(service.setMuted(true), throwsA(isA<DeviceOfflineException>()));
    });
  });

  group('添加设备：列出附近所有 BLE 设备，用户自己选', () {
    const c = '5C:F3:70:AA:BB:CC';
    const d = 'D8:3A:DD:11:22:33';

    test('列出所有在广播的设备：FORMS 在前，其次有名称的按信号强弱，最后没名称的；只列不连', () async {
      central
        ..add(forms(a, systemConnected: false)..rssi = -80)
        ..add(SimulatedPeripheral(id: b, name: 'BT05', systemConnected: false, rssi: -50))
        ..add(SimulatedPeripheral(id: c, name: '', systemConnected: false, rssi: -40))
        ..add(SimulatedPeripheral(
            id: d, name: 'Mi Band', systemConnected: false, rssi: -70, hasTransparentService: false));
      service = start();
      await service.ready;
      service.suspend(); // 不让后台查找先把 FORMS 连走

      final lists = await service.scanNearby().toList();
      final last = lists.last;
      expect(last.map((n) => n.id), [a, b, d, c]);
      expect(last.map((n) => n.isPlayer), [true, false, false, false]);
      expect(last.first.rssi, -80);
      expect(last.last.hasName, isFalse);
      expect(service.devices, isEmpty, reason: '只是列出来，不自动连');
    });

    test('名称不是 FORMS 的播放器（BLE 广播名不一样）：选了就能连上、成为当前设备、记入历史；之后按设备标识自动重连',
        () async {
      final history = InMemoryDeviceHistoryStore();
      central.add(SimulatedPeripheral(id: b, name: 'BT05', systemConnected: false));
      await boot([forms(a)], history: history);
      expect(service.devices.map((d) => d.id), [a], reason: '名称不是 FORMS 的不自动连');

      final found = await service.scanNearby().toList();
      expect(found.last.map((n) => n.id), contains(b));
      await service.addDevice(b);

      expect(service.currentDevice, const Device(id: b, name: 'BT05', isOnline: true));
      expect(service.currentDevice!.canControl, isTrue);
      expect((await history.load()).first.deviceId, b);

      central.powerOff(b);
      await until(() => !device(b).isOnline);
      central.powerOn(b);
      await until(() => device(b).isOnline, reason: '以前添加过的设备按标识自动重连');
    });

    test('不是我们的播放器（型号不对 / 没有透传服务）：DeviceNotSupportedException，不加入列表', () async {
      central
        ..add(SimulatedPeripheral(
            id: b, name: 'BT05', systemConnected: false, dsp: SimulatedDsp(modelCode: 0x7F)))
        ..add(SimulatedPeripheral(
            id: d, name: 'Mi Band', systemConnected: false, hasTransparentService: false));
      await boot([forms(a)]);
      await service.scanNearby().toList();

      await expectLater(service.addDevice(b), throwsA(isA<DeviceNotSupportedException>()));
      await expectLater(service.addDevice(d), throwsA(isA<DeviceNotSupportedException>()));
      expect(service.devices.map((d) => d.id), [a]);
      expect(service.currentDevice?.id, a);
      expect(central.isConnected(b), isFalse);
      expect(notForms, isEmpty, reason: '手动添加的由添加设备页自己提示，主页不重复提示');
    });

    test('连不上（设备已经关机、走远）：DeviceConnectException', () async {
      central.add(SimulatedPeripheral(id: b, name: 'BT05', systemConnected: false));
      await boot([forms(a)]);
      await service.scanNearby().toList();
      central.powerOff(b);

      await expectLater(service.addDevice(b), throwsA(isA<DeviceConnectException>()));
      expect(service.currentDevice?.id, a);
    });

    test('固件不应答的播放器：握手检验不通过，当作不是 Forms（DeviceNotSupportedException），不提示升级固件', () async {
      central.add(SimulatedPeripheral(
          id: b, name: 'BT05', systemConnected: false, dsp: SimulatedDsp(legacyFirmware: true)));
      await boot([forms(a)]);
      await expectLater(service.addDevice(b), throwsA(isA<DeviceNotSupportedException>()));
      expect(service.currentDevice?.id, a);
      expect(service.devices.map((d) => d.id), isNot(contains(b)));
    });

    test('已经在线的设备：直接切换过去', () async {
      await boot([forms(a), forms(b)]);
      await until(() => device(b).isOnline);
      await service.addDevice(b);
      expect(service.currentDevice?.id, b);
    });

    test('添加设备页扫描期间后台不扫描；扫描结束后后台恢复', () async {
      service = start(nearbyScanTimeout: const Duration(seconds: 2));
      await service.ready;
      await until(() => central.isScanning, reason: '没有设备时后台在扫描');

      final sub = service.scanNearby().listen((_) {});
      await pumpEventQueue();
      final scans = central.scanCount;
      await Future<void>.delayed(retryInterval * 4);
      expect(central.scanCount, scans, reason: '后台不再开新的扫描');

      await sub.cancel();
      await until(() => central.scanCount > scans, reason: '后台恢复扫描');
    });

    test('NO_ACK：选了带透传服务的设备不握手直接连上', () async {
      central.add(SimulatedPeripheral(
          id: b, name: 'BT05', systemConnected: false, dsp: SimulatedDsp(legacyFirmware: true)));
      await boot([forms(a)], noAck: true);
      await service.scanNearby().toList();
      await service.addDevice(b);
      expect(service.currentDevice, const Device(id: b, name: 'BT05', isOnline: true));
    });
  });

  group('免应答模式（NO_ACK，临时）', () {
    test('固件不回应答：不握手，直接在线、能控制，指令都送到设备，记入历史', () async {
      final history = InMemoryDeviceHistoryStore();
      await boot([forms(a, dsp: SimulatedDsp(legacyFirmware: true))],
          history: history, noAck: true);

      expect(service.currentDevice,
          const Device(id: a, name: 'FORMS', isOnline: true));
      expect(service.currentDevice!.canControl, isTrue);
      expect(dspOf(a).received, isEmpty, reason: '不发 GET_DEVICE_INFO / GET_STATE');
      expect(service.state, const DeviceState.initial().copyWith(eq: () => EqSettings.flat),
          reason: '读不到 EQ，按出厂状态显示，能发 SET_EQ');

      final watch = Stopwatch()..start();
      await service.setVolume(78);
      await service.setGain(Gain.high);
      await service.setMuted(true);
      await service.setWorkMode(WorkMode.bluetooth);
      await service.setLoMode(true);
      expect(watch.elapsed, lessThan(commandTimeout), reason: '不等应答');

      expect(service.state.volume, 78);
      expect(service.state.gain, Gain.high);
      expect(service.state.isMuted, isTrue);
      expect(service.state.workMode, WorkMode.bluetooth);
      expect(service.state.isLineOut, isTrue);
      await until(() => dspOf(a).received.length == 5);
      expect(dspOf(a).received.map((f) => f.cmd),
          [Cmd.setVolume, Cmd.setGain, Cmd.setMute, Cmd.setWorkMode, Cmd.setLoMode]);
      expect((await history.load()).map((e) => e.deviceId), [a]);
    });

    test('设备上的按键上报照常更新界面', () async {
      await boot([forms(a)], noAck: true);
      dspOf(a).pressButtons(muted: true, volume: 64);
      await until(() => service.state.isMuted);
      expect(service.state.volume, 100);
    });

    test('名称不是 FORMS 的设备照样不连', () async {
      central.add(SimulatedPeripheral(id: b, name: 'BT05'));
      await boot([forms(a)], noAck: true);
      await Future<void>.delayed(retryInterval * 3);
      expect(service.devices.map((d) => d.id), [a]);
    });
  });

  group('C-02 / C-03 / C-04 控制', () {
    test('C-02 旋钮转到 L/M/H：只发 SET_GAIN，以回传为准，不改变音量和 LO 模式', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = dspOf(a).received.length;

      await service.setGain(Gain.high);
      expect(service.state.gain, Gain.high);
      expect(service.state.isLineOut, isFalse);
      expect(service.state.volume, 50);
      expect(dspOf(a).received.skip(before).map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setGain, 0x02),
      ]);
    });

    test('C-02 LO 开关切到 LO：只发 SET_LO_MODE(01)，增益档位保留，不改变音量', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = dspOf(a).received.length;

      await service.setLoMode(true);
      expect(dspOf(a).received.skip(before).map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setLoMode, 0x01),
      ]);
      expect(service.state.isLineOut, isTrue);
      expect(service.state.gain, Gain.mid, reason: 'gain 保留切到 LO 之前的档位');
      expect(service.state.volume, 50);
      expect(dspOf(a).status.isLineOut, isTrue);
    });

    test('C-02 SET_LO_MODE 被拒：用应答里的当前值恢复，抛 DeviceCommandException', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      dspOf(a).injectStatus(ProtocolStatus.outOfRange);
      await expectLater(service.setLoMode(true), throwsA(isA<DeviceCommandException>()));
      expect(service.state.isLineOut, isFalse);
    });

    test('setLoMode：直接切 LO 模式，不改增益档位', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      await service.setLoMode(true);
      expect(service.state.isLineOut, isTrue);
      await service.setLoMode(false);
      expect(service.state.isLineOut, isFalse);
      expect(service.state.gain, Gain.mid);
      expect(dspOf(a).received.where((f) => f.cmd == Cmd.setLoMode).map((f) => f.payload.single),
          [0x01, 0x00]);
    });

    test('音量：界面 78 → 设备 49，界面保留 78；设备按键 ±4 后按设备值显示', () async {
      await boot([forms(a)]);

      await service.setVolume(78);
      expect(dspOf(a).status.volume, 49);
      expect(service.state.volume, 78);

      dspOf(a).pressVolumeKey(up: true); // 49 → 53
      await until(() => service.state.volume == 83);

      await service.setVolume(0);
      expect(dspOf(a).status.volume, 0);
      await service.setVolume(100);
      expect(dspOf(a).status.volume, 64);
      expect(service.state.volume, 100);
    });

    test('静音：以设备回传为准，不改变音量', () async {
      await boot([forms(a)]);
      await service.setMuted(true);
      expect(service.state.isMuted, isTrue);
      expect(service.state.volume, 50);
      expect(dspOf(a).status.isMuted, isTrue);
      await service.setMuted(false);
      expect(service.state.isMuted, isFalse);
    });

    test('C-08 工作模式 USB / 蓝牙：发 SET_WORK_MODE 不等应答；设备重启 → 离线 → 自动重连，读到新的工作模式',
        () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = service.state;
      expect(before.workMode, WorkMode.usb);

      final watch = Stopwatch()..start();
      await service.setWorkMode(WorkMode.bluetooth);
      expect(watch.elapsed, lessThan(commandTimeout), reason: '不等应答');
      expect(service.state.workMode, WorkMode.bluetooth, reason: '发出去界面就变');
      expect(dspOf(a).received.last.cmd, Cmd.setWorkMode);
      expect(dspOf(a).received.last.payload, [0x01]);

      // 设备重启：显示离线。
      await until(() => !(service.currentDevice?.isOnline ?? true), reason: '设备重启时应显示离线');
      expect(service.currentDevice?.id, a);

      // 重启完自动重连，GET_STATE 读到新的工作模式，其他状态不变。
      await until(() => service.currentDevice?.canControl ?? false, reason: '重启完应自动重连');
      expect(service.state, before.copyWith(workMode: WorkMode.bluetooth));
      expect(dspOf(a).received.last.cmd, Cmd.getState);
    });

    test('C-08 切换工作模式后蓝牙没断开：界面马上变，等 workModeConfirmDelay 后补读一次确认', () async {
      await boot([forms(a, dsp: SimulatedDsp(restartsOnWorkMode: false))]);
      await until(() => service.currentDevice?.canControl ?? false);
      final sent = dspOf(a).received.length;

      await service.setWorkMode(WorkMode.bluetooth);
      expect(service.state.workMode, WorkMode.bluetooth, reason: '发出去界面就变');
      await Future<void>.delayed(workModeConfirmDelay ~/ 2);
      expect(dspOf(a).received.skip(sent).map((f) => f.cmd), [Cmd.setWorkMode],
          reason: '等待时间没到，不补读');

      await until(() => dspOf(a).received.skip(sent).any((f) => f.cmd == Cmd.getState),
          reason: '等待时间到了应补读状态');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.state.workMode, WorkMode.bluetooth);
      expect(service.currentDevice!.isOnline, isTrue);
    });

    test('C-08 切换工作模式设备没执行、蓝牙也没断：补读后界面退回设备实际的模式', () async {
      await boot([forms(a, dsp: SimulatedDsp(restartsOnWorkMode: false))]);
      await until(() => service.currentDevice?.canControl ?? false);

      dspOf(a).injectStatus(ProtocolStatus.outOfRange);
      await service.setWorkMode(WorkMode.bluetooth);
      expect(service.state.workMode, WorkMode.bluetooth, reason: '不等应答，先按下发的值显示');
      await until(() => service.state.workMode == WorkMode.usb, reason: '补读到设备还是 USB');
      expect(dspOf(a).status.workMode, WorkMode.usb);
    });

    test('切换工作模式的默认等待时间是 10 秒', () {
      final s = BleDeviceService(central: central);
      addTearDown(s.dispose);
      expect(s.workModeConfirmDelay, const Duration(seconds: 10));
    });

    test('连上时从 GET_STATE 读到工作模式、LO 模式和低电量', () async {
      await boot([
        forms(a,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(
                    gain: Gain.low,
                    volume: 32,
                    isMuted: false,
                    workMode: WorkMode.bluetooth,
                    isLineOut: true,
                    isLowBattery: true))),
      ]);
      await until(() => service.state.workMode == WorkMode.bluetooth);
      expect(service.state,
          const DeviceState(
              gain: Gain.low,
              volume: 50,
              isMuted: false,
              workMode: WorkMode.bluetooth,
              isLineOut: true,
              isLowBattery: true,
              eq: EqSettings.flat));
    });

    test('设备上切换工作模式（NOTIFY_STATE）：界面跟着变', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);

      dspOf(a).switchWorkMode(WorkMode.bluetooth);
      await until(() => service.state.workMode == WorkMode.bluetooth);
      expect(service.state.volume, 50, reason: '其他状态不变');
    });

    test('D-03 设备上报低电量 / 恢复正常：界面跟着变', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);

      dspOf(a).setLowBattery(true);
      await until(() => service.state.isLowBattery);
      expect(service.state.volume, 50, reason: '其他状态不变');
      dspOf(a).setLowBattery(false);
      await until(() => !service.state.isLowBattery);
    });

    test('设备上按键（NOTIFY_STATE）：界面跟着变', () async {
      await boot([forms(a)]);
      dspOf(a).pressButtons(gain: Gain.low, volume: 8, muted: true);
      await until(() => service.state.isMuted);
      expect(service.state,
          const DeviceState(gain: Gain.low, volume: 13, isMuted: true, eq: EqSettings.flat));
    });

    test('设备上切到 LO / 关掉 LO：界面跟着变，增益档位保留', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      dspOf(a).pressButtons(gain: Gain.high);
      dspOf(a).pressLoKey();
      await until(() => service.state.isLineOut);
      expect(service.state.gain, Gain.high);
      dspOf(a).pressLoKey();
      await until(() => !service.state.isLineOut);
      expect(service.state.gain, Gain.high);
    });
  });

  group('EQ（协议 5.9）', () {
    test('连上后 EQ 是 App 记住的曲线（新设备是平的）；SET_EQ 只下发一个频点，以应答为准', () async {
      await boot([forms(a)]);
      await until(() => service.state.eq != null);
      expect(service.state.eq, EqSettings.flat);

      await service.setEq(const EqPoint(1, 5));
      await service.setEq(const EqPoint(9, -6));
      expect(service.state.eq, EqSettings.flat.withBand(1, 5).withBand(9, -6));
      expect(dspOf(a).eq.bands[9], -6);
      expect(dspOf(a).received.last.cmd, Cmd.setEq);
      expect(dspOf(a).received.last.payload, [0x09, 0x06]);
    });

    test('设备上按键（NOTIFY_STATE）和重读状态（GET_STATE）不影响 App 的 EQ 曲线', () async {
      await boot([forms(a)]);
      await until(() => service.state.eq != null);
      await service.setEq(const EqPoint(0, 6));
      await service.setEq(const EqPoint(9, -6));
      dspOf(a).pressButtons(muted: true);
      await until(() => service.state.isMuted);
      expect(service.state.eq!.bands[0], 6);
      expect(service.state.eq!.bands[9], -6);
      await service.selectDevice(a); // 切换设备时重读 GET_STATE
      expect(dspOf(a).received.last.cmd, Cmd.getState);
      expect(service.state.eq, EqSettings.flat.withBand(0, 6).withBand(9, -6));
    });

    test('不支持 EQ 的固件（SET_EQ 回 02）：抛 DeviceCommandException，其他照常能控制', () async {
      await boot([forms(a, dsp: SimulatedDsp(unsupportedCommands: {Cmd.setEq}))]);
      await until(() => service.state.gain == Gain.mid && service.currentDevice!.canControl);
      await expectLater(
          service.setEq(const EqPoint(0, 6)), throwsA(isA<DeviceCommandException>()));
      expect(service.state.eq, EqSettings.flat);
      await service.setMuted(true);
      expect(service.state.isMuted, isTrue);
    });
  });

  group('滤波器（协议 5.10）', () {
    test('连上时从 GET_STATE 读到；SET_FILTER 只改滤波器，以应答为准', () async {
      await boot([
        forms(a,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(
                    gain: Gain.mid,
                    volume: 32,
                    isMuted: false,
                    filter: DigitalFilter.lowDispersionShortDelay))),
      ]);
      await until(() => service.state.filter == DigitalFilter.lowDispersionShortDelay);

      final before = service.state;
      await service.setFilter(DigitalFilter.slowRollOff);
      expect(dspOf(a).received.last.cmd, Cmd.setFilter);
      expect(dspOf(a).received.last.payload, [0x01]);
      expect(service.state, before.copyWith(filter: DigitalFilter.slowRollOff));
    });

    test('设备上报（NOTIFY_STATE）带了新的滤波器：状态跟着变', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      dspOf(a).pressButtons(filter: DigitalFilter.superSlowRollOff);
      await until(() => service.state.filter == DigitalFilter.superSlowRollOff);
      expect(service.state.volume, 50, reason: '其他状态不变');
    });

    test('设备拒绝：用应答里的当前值恢复，抛 DeviceCommandException', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = service.state.filter;
      dspOf(a).injectStatus(ProtocolStatus.outOfRange);
      await expectLater(service.setFilter(DigitalFilter.slowRollOff),
          throwsA(isA<DeviceCommandException>()));
      expect(service.state.filter, before);
    });
  });

  group('C-06 指令失败', () {
    test('2 秒（测试里缩短）没应答：把当前值重新推给界面，抛 DeviceCommandException', () async {
      await boot([forms(a)]);
      await until(() => service.state.eq != null);
      final states = <DeviceState>[];
      service.stateStream.listen(states.add);

      dspOf(a).dropReplies();
      final watch = Stopwatch()..start();
      await expectLater(service.setMuted(true), throwsA(isA<DeviceCommandException>()));
      expect(watch.elapsed, greaterThanOrEqualTo(commandTimeout));
      await pumpEventQueue();
      expect(states.first.isMuted, isFalse, reason: '界面恢复为设备当前值');

      // 设备其实执行了：超时后补读一次，界面和设备保持一致（N-02）。
      await until(() => service.state.isMuted);
      expect(dspOf(a).received.last.cmd, Cmd.getState);
    });

    test('设备拒绝（参数超出范围）：用应答里的当前值恢复界面', () async {
      await boot([forms(a)]);
      dspOf(a).pressButtons(volume: 20); // 设备上音量已经变成 20，上报在路上
      dspOf(a).injectStatus(ProtocolStatus.outOfRange);

      await expectLater(service.setVolume(90), throwsA(isA<DeviceCommandException>()));
      expect(service.state.volume, 32, reason: '硬件 20 → 界面 32');
      expect(dspOf(a).status.volume, 20);
    });

    test('设备忙：自动重发一次后成功，界面不报错（协议 7.1）', () async {
      await boot([forms(a)]);
      dspOf(a).injectStatus(ProtocolStatus.busy);
      await service.setGain(Gain.low);
      expect(service.state.gain, Gain.low);
    });

    test('指令还没应答设备就断开：按离线处理', () async {
      await boot([forms(a, dsp: SimulatedDsp(responseDelay: const Duration(milliseconds: 60)))]);
      final pending = service.setMuted(true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      central.powerOff(a);
      await expectLater(pending, throwsA(isA<DeviceOfflineException>()));
      await until(() => !device(a).isOnline);
    });
  });

  test('C-07 没有设备、设备离线时调用控制方法：抛 DeviceOfflineException', () async {
    service = start();
    await service.ready;
    await expectLater(service.setVolume(10), throwsA(isA<DeviceOfflineException>()));
    await expectLater(service.setMuted(true), throwsA(isA<DeviceOfflineException>()));
    await expectLater(service.setGain(Gain.low), throwsA(isA<DeviceOfflineException>()));
    await expectLater(service.setLoMode(true), throwsA(isA<DeviceOfflineException>()));
    await expectLater(
        service.setFilter(DigitalFilter.slowRollOff), throwsA(isA<DeviceOfflineException>()));
  });

  test('D-10 本地名称保存在本机，重启后还在', () async {
    final names = InMemoryDeviceNameStore();
    central.add(forms(a));
    service = start(names: names);
    await service.ready;
    await until(() => service.currentDevice?.isOnline ?? false);

    await service.renameDevice(a, ' 客厅 ');
    expect(service.currentDevice?.displayName, '客厅');
    expect(await names.load(), {a: '客厅'});
    await service.renameDevice(a, '  ');
    expect(service.currentDevice?.displayName, 'FORMS');
  });

  group('联调：日志页的调试按钮（测试版，免应答）', () {
    late BleLog log;
    List<String> texts() => log.entries.map((e) => e.text).toList();

    setUp(() => log = BleLog());

    test('GET_DEVICE_INFO / GET_STATE 回复正确：记下发出、收到的字节和“检验通过”', () async {
      await boot([forms(a)], noAck: true, log: log);
      expect(dspOf(a).received, isEmpty, reason: '免应答模式连上时不握手');

      await service.debugGetDeviceInfo();
      expect(texts(), contains('发送 GET_DEVICE_INFO：A5 5A 01 01 01 00 68 AA 55'));
      expect(texts(), contains('收到：A5 5A 01 00 81 04 00 01 01 00 27 AA 55'));
      expect(texts().last, 'GET_DEVICE_INFO 检验通过：协议版本 01，型号 Forms，工作模式 usb');

      await service.debugGetState();
      expect(texts(), contains(startsWith('发送 GET_STATE：')));
      expect(texts().last, startsWith('GET_STATE 检验通过：增益 M，音量 32，静音 false'));
    });

    test('设备不回：检验不通过，原因是超时', () async {
      await boot([forms(a, dsp: SimulatedDsp(legacyFirmware: true))], noAck: true, log: log);
      await service.debugGetDeviceInfo();
      expect(texts().last, startsWith('GET_DEVICE_INFO 检验不通过：超时'));
    });

    test('型号不对：检验不通过，写出收到的型号', () async {
      await boot([forms(a, dsp: SimulatedDsp(modelCode: 0x07))], noAck: true, log: log);
      await service.debugGetDeviceInfo();
      expect(texts().last, startsWith('GET_DEVICE_INFO 检验不通过：型号 07 不是 Forms（应为 01）'));
    });

    test('回了错误状态码：写出状态码', () async {
      await boot([forms(a, dsp: SimulatedDsp(protocolVersion: 0x02))], noAck: true, log: log);
      await service.debugGetDeviceInfo();
      expect(texts().last, startsWith('GET_DEVICE_INFO 检验不通过：设备回了状态码 05'));
    });
  });
}

/// 查系统设备正常，扫描时报没有权限；其余照常转给 [SimulatedBleCentral]。
class _DenyScanCentral implements BleCentral {
  _DenyScanCentral(this._inner);

  final SimulatedBleCentral _inner;

  @override
  Stream<BleDevice> scan({required Duration timeout}) =>
      Stream.error(const BlePermissionException());

  @override
  Stream<BleAdapterState> get adapterState => _inner.adapterState;

  @override
  Stream<BleConnectionEvent> get connectionEvents => _inner.connectionEvents;

  @override
  Future<List<BleDevice>> systemDevices({required List<String> serviceUuids}) =>
      _inner.systemDevices(serviceUuids: serviceUuids);

  @override
  Future<void> connect(String deviceId, {Duration timeout = const Duration(seconds: 15)}) =>
      _inner.connect(deviceId, timeout: timeout);

  @override
  Future<void> disconnect(String deviceId) => _inner.disconnect(deviceId);

  @override
  Future<void> discoverServices(String deviceId) => _inner.discoverServices(deviceId);

  @override
  Stream<Uint8List> notifications(String deviceId, String serviceUuid, String characteristicUuid) =>
      _inner.notifications(deviceId, serviceUuid, characteristicUuid);

  @override
  Future<void> setNotify(String deviceId, String serviceUuid, String characteristicUuid,
          {required bool enabled}) =>
      _inner.setNotify(deviceId, serviceUuid, characteristicUuid, enabled: enabled);

  @override
  Future<void> writeWithoutResponse(
          String deviceId, String serviceUuid, String characteristicUuid, Uint8List data) =>
      _inner.writeWithoutResponse(deviceId, serviceUuid, characteristicUuid, data);
}

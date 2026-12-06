import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/ble/ble_central.dart';
import 'package:bt_remote/ble/simulated_ble_central.dart';
import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/models/work_mode.dart';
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

  BleDeviceService start({
    DeviceHistoryStore? history,
    DeviceNameStore? names,
    DateTime Function()? clock,
  }) {
    final s = BleDeviceService(
      central: central,
      history: history,
      names: names,
      clock: clock,
      scanTimeout: scanTimeout,
      retryInterval: retryInterval,
      commandTimeout: commandTimeout,
    );
    services.add(s);
    return s;
  }

  SimulatedPeripheral forms(String id, {SimulatedDsp? dsp, bool systemConnected = true}) =>
      SimulatedPeripheral(id: id, dsp: dsp, systemConnected: systemConnected);

  /// 模拟器上挂好设备后启动 Service，等第一轮找完。
  Future<void> boot(List<SimulatedPeripheral> peripherals,
      {DeviceHistoryStore? history}) async {
    for (final p in peripherals) {
      central.add(p);
    }
    service = start(history: history);
    await service.ready;
    await until(() => service.devices.any((d) => d.isOnline), reason: '没有设备上线');
  }

  Device device(String id) => service.devices.firstWhere((d) => d.id == id);
  SimulatedDsp dspOf(String id) => central.peripheral(id).dsp;

  setUp(() {
    central = SimulatedBleCentral(latency: const Duration(milliseconds: 1));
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
      await until(() => service.state.outputMode == OutputMode.high);
      // 硬件 40 → 界面 63（除以 0.64 向上取整）。
      expect(service.state, const DeviceState(gain: Gain.high, volume: 63, isMuted: true));
      expect(dspOf(a).received.map((f) => f.cmd).take(2), [Cmd.getDeviceInfo, Cmd.getState]);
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
    });

    test('名称是 FORMS 但没有透传服务：不显示', () async {
      await boot([
        forms(a),
        SimulatedPeripheral(id: b, hasTransparentService: false),
      ]);
      await service.refresh();
      await until(() => !central.isConnected(b));

      expect(service.devices.map((d) => d.id), [a]);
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

  group('#74 兜底：系统里没有已连接的设备时后台扫描', () {
    test('系统已连接能找到：不扫描', () async {
      await boot([forms(a)]);
      await service.refresh();
      expect(central.scanCount, 0);
      expect(central.isScanning, isFalse);
    });

    test('系统里没有：扫描到 FORMS 后自动连接并握手', () async {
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
      expect(service.state.outputMode, OutputMode.mid);

      final currents = <String?>[];
      service.currentDeviceStream.listen((d) => currents.add(d?.id));
      final before = dspOf(b).received.length;
      await service.selectDevice(b);

      expect(currents, [b]);
      expect(service.state,
          const DeviceState(gain: Gain.low, isLineOut: true, volume: 100, isMuted: false));
      expect(dspOf(b).received.skip(before).map((f) => f.cmd), [Cmd.getState],
          reason: '切换时重新读一次状态');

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
      await expectLater(
          service.setOutputMode(OutputMode.low), throwsA(isA<DeviceOfflineException>()));
      await expectLater(service.selectDevice('nope'), throwsArgumentError);
    });
  });

  group('D-08 旧固件', () {
    test('GET_DEVICE_INFO 没应答：在线但需要升级固件，不能控制，不记入历史', () async {
      final history = InMemoryDeviceHistoryStore();
      await boot([forms(a, dsp: SimulatedDsp(legacyFirmware: true))], history: history);

      expect(
          service.currentDevice,
          const Device(
              id: a,
              name: 'FORMS',
              isOnline: true,
              problem: DeviceProblem.firmwareUpdateRequired));
      expect(service.currentDevice!.canControl, isFalse);
      await expectLater(service.setVolume(10), throwsA(isA<DeviceOfflineException>()));
      expect(await history.load(), isEmpty);

      central.powerOff(a);
      await until(() => service.devices.isEmpty);
      expect(service.currentDevice, isNull);
    });

    test('设备不认 App 的协议版本（回状态码 05）：需要升级固件', () async {
      await boot([forms(a, dsp: SimulatedDsp(protocolVersion: 0x02))]);
      expect(device(a).problem, DeviceProblem.firmwareUpdateRequired);
    });

    test('设备的协议版本比 App 新：提示更新 App，不能控制', () async {
      await boot([forms(a, dsp: SimulatedDsp(reportedProtocolVersion: 0x02))]);
      expect(device(a).problem, DeviceProblem.appUpdateRequired);
      expect(device(a).isOnline, isTrue);
      await expectLater(service.setMuted(true), throwsA(isA<DeviceOfflineException>()));
    });
  });

  group('C-02 / C-03 / C-04 控制', () {
    test('C-02 旋钮转到 L/M/H（增益模式下）：只发 SET_GAIN，以回传为准，不改变音量', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = dspOf(a).received.length;

      await service.setOutputMode(OutputMode.high);
      expect(service.state.gain, Gain.high);
      expect(service.state.outputMode, OutputMode.high);
      expect(service.state.volume, 50);
      expect(dspOf(a).received.skip(before).map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setGain, 0x02),
      ]);
    });

    test('C-02 旋钮转到 LO：只发 SET_LO_MODE(01)，增益档位保留，旋钮停在 LO', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = dspOf(a).received.length;

      await service.setOutputMode(OutputMode.lineOut);
      expect(dspOf(a).received.skip(before).map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setLoMode, 0x01),
      ]);
      expect(service.state.isLineOut, isTrue);
      expect(service.state.gain, Gain.mid, reason: 'gain 保留切到 LO 之前的档位');
      expect(service.state.outputMode, OutputMode.lineOut);
      expect(service.state.volume, 50);
      expect(dspOf(a).status.isLineOut, isTrue);
    });

    test('C-02 LO 模式下转到 L/M/H：先发 SET_LO_MODE(00)，再发 SET_GAIN', () async {
      await boot([
        forms(a,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(
                    gain: Gain.mid, isLineOut: true, volume: 32, isMuted: false))),
      ]);
      await until(() => service.currentDevice?.canControl ?? false);
      expect(service.state.outputMode, OutputMode.lineOut);
      final states = <DeviceState>[];
      service.stateStream.listen(states.add);
      final before = dspOf(a).received.length;

      await service.setOutputMode(OutputMode.high);
      expect(dspOf(a).received.skip(before).map((f) => (f.cmd, f.payload.single)), [
        (Cmd.setLoMode, 0x00),
        (Cmd.setGain, 0x02),
      ]);
      expect(service.state.isLineOut, isFalse);
      expect(service.state.outputMode, OutputMode.high);
      await pumpEventQueue();
      expect(states.map((s) => s.outputMode), [OutputMode.mid, OutputMode.high]);
    });

    test('C-02 LO 模式下转到 L，SET_LO_MODE 失败：不再发 SET_GAIN，界面留在 LO', () async {
      await boot([
        forms(a,
            dsp: SimulatedDsp(
                initial: const DeviceStatus(
                    gain: Gain.mid, isLineOut: true, volume: 32, isMuted: false))),
      ]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = dspOf(a).received.length;

      dspOf(a).injectStatus(ProtocolStatus.outOfRange);
      await expectLater(
          service.setOutputMode(OutputMode.low), throwsA(isA<DeviceCommandException>()));
      expect(dspOf(a).received.skip(before).map((f) => f.cmd), [Cmd.setLoMode]);
      expect(service.state.outputMode, OutputMode.lineOut);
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

    test('C-08 工作模式 USB / 蓝牙：发 SET_WORK_MODE，以回传为准，不改变其他状态', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      final before = service.state;
      expect(before.workMode, WorkMode.usb);

      await service.setWorkMode(WorkMode.bluetooth);
      expect(dspOf(a).status.workMode, WorkMode.bluetooth);
      expect(service.state, before.copyWith(workMode: WorkMode.bluetooth));
      expect(dspOf(a).received.last.cmd, Cmd.setWorkMode);
      expect(dspOf(a).received.last.payload, [0x01]);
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
              isLowBattery: true));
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
      expect(service.state, const DeviceState(gain: Gain.low, volume: 13, isMuted: true));
    });

    test('设备上的模式键切到 LO：旋钮跟着到 LO 档', () async {
      await boot([forms(a)]);
      await until(() => service.currentDevice?.canControl ?? false);
      dspOf(a).pressButtons(gain: Gain.high);
      dspOf(a).pressModeKey();
      await until(() => service.state.isLineOut);
      expect(service.state.outputMode, OutputMode.lineOut);
      expect(service.state.gain, Gain.high);
    });
  });

  group('C-06 指令失败', () {
    test('2 秒（测试里缩短）没应答：把当前值重新推给界面，抛 DeviceCommandException', () async {
      await boot([forms(a)]);
      await until(() => dspOf(a).received.length >= 2);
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
      await service.setOutputMode(OutputMode.low);
      expect(service.state.outputMode, OutputMode.low);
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
    await expectLater(
        service.setOutputMode(OutputMode.low), throwsA(isA<DeviceOfflineException>()));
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
}

/// 查系统设备正常，扫描时报没有权限；其余照常转给 [SimulatedBleCentral]。
class _DenyScanCentral implements BleCentral {
  _DenyScanCentral(this._inner);

  final SimulatedBleCentral _inner;

  @override
  Stream<BleDevice> scan({required String name, required Duration timeout}) =>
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

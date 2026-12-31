import 'dart:async';

import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/nearby_device.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/services/device_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只记录调用、不自动回传的假 Service。
class _RecordingDeviceService implements DeviceService {
  _RecordingDeviceService({this.state = const DeviceState.initial()});

  final volumeCalls = <int>[];

  /// 每次 setVolume 的 waitForReply，和 [volumeCalls] 一一对应。
  final volumeWaits = <bool>[];
  final gainCalls = <Gain>[];
  final loModeCalls = <bool>[];
  final workModeCalls = <WorkMode>[];
  final eqCalls = <EqPoint>[];
  final filterCalls = <DigitalFilter>[];
  final _state = StreamController<DeviceState>.broadcast();
  final _devices = StreamController<List<Device>>.broadcast();
  final _current = StreamController<Device?>.broadcast();

  void push(DeviceState s) => _state.add(s);

  /// 当前设备 a 上线 / 下线（相当于 Service 推送设备列表和当前设备）。
  void setOnline(bool online) {
    devices = [
      Device(id: 'a', name: 'A', isOnline: online),
      devices[1],
    ];
    _devices.add(devices);
    _current.add(devices.first);
  }

  @override
  List<Device> devices = const [
    Device(id: 'a', name: 'A', isOnline: true),
    Device(id: 'b', name: 'B', isOnline: false),
  ];

  @override
  Device? get currentDevice => devices.first;

  @override
  final DeviceState state;

  @override
  Stream<List<Device>> get devicesStream => _devices.stream;

  @override
  Stream<Device?> get currentDeviceStream => _current.stream;

  @override
  Stream<DeviceState> get stateStream => _state.stream;

  @override
  BluetoothStatus get bluetoothStatus => BluetoothStatus.ready;

  @override
  Stream<BluetoothStatus> get bluetoothStatusStream => const Stream.empty();

  @override
  Stream<String> get notFormsDevices => const Stream.empty();

  @override
  Future<void> refresh() async {}

  @override
  void suspend() {}

  @override
  Future<void> selectDevice(String deviceId) async {}

  @override
  Stream<List<NearbyDevice>> scanNearby() => const Stream.empty();

  @override
  Future<void> addDevice(String deviceId) async {}

  @override
  Future<void> setGain(Gain gain) async => gainCalls.add(gain);

  @override
  Future<void> setLoMode(bool lineOut) async => loModeCalls.add(lineOut);

  @override
  Future<void> renameDevice(String deviceId, String? localName) async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setVolume(int volume, {bool waitForReply = true}) async {
    volumeCalls.add(volume);
    volumeWaits.add(waitForReply);
  }

  @override
  Future<void> setWorkMode(WorkMode mode) async => workModeCalls.add(mode);

  @override
  Future<void> setEq(EqPoint point) async => eqCalls.add(point);

  @override
  Future<void> setFilter(DigitalFilter filter) async => filterCalls.add(filter);

  @override
  void dispose() {
    _state.close();
    _devices.close();
    _current.close();
  }
}

void main() {
  test('切换滤波器：下发后等设备回传才变；选当前的不发；离线不发', () async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    final initial = vm.filter;

    vm.setFilter(initial);
    expect(service.filterCalls, isEmpty, reason: '和当前的一样，不发');

    vm.setFilter(DigitalFilter.superSlowRollOff);
    expect(service.filterCalls, [DigitalFilter.superSlowRollOff]);
    expect(vm.filter, initial, reason: '以设备回传为准');
    service.push(service.state.copyWith(filter: DigitalFilter.superSlowRollOff));
    await pumpEventQueue();
    expect(vm.filter, DigitalFilter.superSlowRollOff);

    service.setOnline(false);
    await pumpEventQueue();
    vm.setFilter(DigitalFilter.slowRollOff);
    expect(service.filterCalls, hasLength(1), reason: '离线时不下发');
    vm.dispose();
    service.dispose();
  });

  testWidgets('拖动音量：硬件音量变了才发，每 100ms 最多一次，松手时最终值变了再发',
      (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    // 设备当前界面 50 = 硬件 32。51 仍是 32，不发；52 是 33，立即发出。
    vm.onVolumeChangeStart(50);
    for (var v = 51; v <= 60; v++) {
      vm.onVolumeChanged(v.toDouble());
    }
    expect(service.volumeCalls, [52], reason: '第一次硬件音量变化立即发出，其余进入节流');
    expect(vm.sliderVolume, 60, reason: '滑块圆点跟手');
    expect(vm.volume, 50, reason: '数值仍以设备回传为准');

    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [52, 60], reason: '节流窗口结束时补发最新值');

    vm.onVolumeChanged(70);
    vm.onVolumeChangeEnd(72);
    expect(service.volumeCalls, [52, 60, 72]);
    expect(service.volumeWaits, [false, false, true],
        reason: '拖动中途的不等应答，只有松手那条等应答、检验（硬件方 2026-12-13）');

    service.push(const DeviceState(gain: Gain.mid, volume: 72, isMuted: false));
    await tester.pump();
    expect(vm.volume, 72);
    expect(vm.sliderVolume, 72);

    await tester.pump(const Duration(seconds: 1));
    expect(service.volumeCalls, [52, 60, 72], reason: '松手后不再有排队的调用');

    vm.dispose();
    service.dispose();
  });

  testWidgets('换算后的硬件音量没变时，拖动中不发 SET_VOLUME', (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    vm.onVolumeChangeStart(50);
    vm.onVolumeChanged(51); // 51 → 32，和设备当前的 32 相同
    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, isEmpty);

    vm.onVolumeChanged(52); // → 33
    await tester.pump(DeviceViewModel.volumeThrottle);
    vm.onVolumeChanged(53); // 仍是 33
    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [52]);

    vm.onVolumeChanged(51); // → 32，又变了
    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [52, 51]);

    vm.onVolumeChangeEnd(51);
    expect(service.volumeCalls, [52, 51, 51],
        reason: '最终值刚刚发过，但那条没等应答：松手再发一条等应答的');
    expect(service.volumeWaits, [false, false, true]);
    await tester.pump(const Duration(seconds: 1));

    vm.dispose();
    service.dispose();
  });

  testWidgets('音量已经是 100 / 0 时继续往外拖、点按当前刻度：不下发 SET_VOLUME', (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    for (final edge in [100, 0]) {
      service.push(DeviceState(gain: Gain.mid, volume: edge, isMuted: false));
      await tester.pump();
      service.volumeCalls.clear();

      // 拖到头以后滚筒不再转，只剩开始和松手。
      vm.onVolumeChangeStart(edge.toDouble());
      vm.onVolumeChangeEnd(edge.toDouble());
      // 反复拖几次，或者点按当前刻度（开始、变化、松手都是同一个值）。
      for (var i = 0; i < 3; i++) {
        vm.onVolumeChangeStart(edge.toDouble());
        vm.onVolumeChanged(edge.toDouble());
        vm.onVolumeChangeEnd(edge.toDouble());
        await tester.pump(DeviceViewModel.volumeThrottle);
      }
      expect(service.volumeCalls, isEmpty, reason: '音量 $edge 没变，不该发');
      expect(vm.sliderVolume, edge);
    }

    // 从 0 拖开再拖回 0：中途发过别的值，松手的 0 和最近一次发的不同，要发。
    vm.onVolumeChangeStart(0);
    vm.onVolumeChanged(10);
    vm.onVolumeChangeEnd(0);
    expect(service.volumeCalls, [10, 0]);
    await tester.pump(const Duration(seconds: 1));

    vm.dispose();
    service.dispose();
  });

  testWidgets('C-06：音量指令失败 → 指针回到设备当前值，并发出一次失败通知', (tester) async {
    final service = MockDeviceService();
    final vm = DeviceViewModel(service);
    var failures = 0;
    vm.commandFailures.listen((_) => failures++);

    // 点按刻度：只发一条指令。
    service.failNextCommand();
    vm.onVolumeChangeStart(50);
    vm.onVolumeChangeEnd(80);
    expect(vm.sliderVolume, 80, reason: '松手后指针先停在手指的位置');

    await tester.pump(const Duration(milliseconds: 150));
    expect(failures, 1);
    expect(vm.volume, 50);
    expect(vm.sliderVolume, 50, reason: '失败后指针回到设备当前值，不用等 800ms');

    // 拖动中途某一条失败、松手时的最终值成功：提示一次，指针留在最终值。
    service.failNextCommand();
    vm.onVolumeChangeStart(50);
    vm.onVolumeChanged(70); // 这一条失败
    vm.onVolumeChangeEnd(80); // 这一条成功
    await tester.pump(const Duration(milliseconds: 150));
    expect(failures, 2);
    expect(vm.volume, 80);
    expect(vm.sliderVolume, 80);

    // 静音指令失败不影响音量指针；下一次照常成功。
    service.failNextCommand();
    vm.setMuted(true);
    await tester.pump(const Duration(milliseconds: 150));
    expect(failures, 3);
    expect(vm.isMuted, isFalse);
    vm.setMuted(true);
    await tester.pump(const Duration(milliseconds: 150));
    expect(vm.isMuted, isTrue);
    expect(failures, 3);
    await tester.pump(const Duration(seconds: 1));

    vm.dispose();
    service.dispose();
  });

  testWidgets('LO 模式：音量停在设备里的值（不跳到 100），不能调，也不下发 SET_VOLUME；切回后接着用原来的音量',
      (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    const lo = DeviceState(gain: Gain.high, isLineOut: true, volume: 30, isMuted: false);

    // 拖到一半时设备切到了 LO：这次拖动作废。
    vm.onVolumeChangeStart(50);
    vm.onVolumeChanged(60);
    expect(service.volumeCalls, [60]);
    service.push(lo);
    await tester.pump();
    expect(vm.isLineOut, isTrue);
    expect(vm.canAdjustGain, isFalse, reason: 'LO 模式下旋钮置灰');
    expect(vm.isVolumeFixed, isTrue);
    expect(vm.canAdjustVolume, isFalse);
    expect(vm.volume, 30, reason: '设备里存的音量，不跳到 100');
    expect(vm.sliderVolume, 30, reason: '拖到一半的 60 作废，指针回到设备的音量');
    vm.onVolumeChanged(70);
    vm.onVolumeChangeEnd(70);
    await tester.pump(DeviceViewModel.volumeThrottle);

    // LO 下点按、拖动都不起作用。
    vm.onVolumeChangeStart(100);
    vm.onVolumeChanged(40);
    vm.onVolumeChangeEnd(40);
    await tester.pump(const Duration(seconds: 1));
    expect(service.volumeCalls, [60]);
    expect(vm.volume, 30);
    expect(vm.sliderVolume, 30);

    // 切回增益档：显示设备里原来的音量，又能调了。
    service.push(lo.copyWith(isLineOut: false));
    await tester.pump();
    expect(vm.canAdjustGain, isTrue);
    expect(vm.gain, Gain.high);
    expect(vm.isVolumeFixed, isFalse);
    expect(vm.volume, 30);
    expect(vm.sliderVolume, 30);
    vm.onVolumeChangeStart(30);
    vm.onVolumeChangeEnd(45);
    expect(service.volumeCalls, [60, 45]);
    await tester.pump(const Duration(seconds: 1));

    vm.dispose();
    service.dispose();
  });

  test('设备列表在线在前、离线在后', () {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    expect(vm.devices.map((d) => d.isOnline), [true, false]);
    vm.dispose();
    service.dispose();
  });

  test('C-08 切换工作模式（蓝牙 / USB）：下发给设备，界面等回传', () async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    expect(vm.workMode, WorkMode.usb);
    vm.setWorkMode(WorkMode.bluetooth);
    expect(service.workModeCalls, [WorkMode.bluetooth]);
    expect(vm.workMode, WorkMode.usb, reason: '设备还没回传');

    service.push(const DeviceState.initial().copyWith(workMode: WorkMode.bluetooth));
    await Future<void>.delayed(Duration.zero);
    expect(vm.workMode, WorkMode.bluetooth);

    vm.setWorkMode(WorkMode.bluetooth);
    expect(service.workModeCalls, hasLength(1), reason: '和当前一样时不发');

    // 设备上按键切回 USB：App 同步。
    service.push(const DeviceState.initial());
    await Future<void>.delayed(Duration.zero);
    expect(vm.workMode, WorkMode.usb);

    vm.dispose();
    service.dispose();
  });

  test('C-02 旋钮 L/M/H：G 模式下转动发 SET_GAIN，界面等回传', () async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    expect(vm.gain, Gain.mid);
    expect(vm.canAdjustGain, isTrue);

    vm.setGain(Gain.high);
    expect(service.gainCalls, [Gain.high]);
    expect(vm.gain, Gain.mid, reason: '设备还没回传');
    service.push(const DeviceState(gain: Gain.high, volume: 50, isMuted: false));
    await Future<void>.delayed(Duration.zero);
    expect(vm.gain, Gain.high);
    vm.dispose();
    service.dispose();
  });

  test('C-02 LO 开关：发 SET_LO_MODE；LO 模式下旋钮置灰，转不动', () async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    expect(vm.isLineOut, isFalse);

    vm.setLoMode(false);
    expect(service.loModeCalls, isEmpty, reason: '和当前一样时不发');
    vm.setLoMode(true);
    expect(service.loModeCalls, [true]);
    expect(vm.isLineOut, isFalse, reason: '设备还没回传');

    service.push(const DeviceState(gain: Gain.low, isLineOut: true, volume: 50, isMuted: false));
    await Future<void>.delayed(Duration.zero);
    expect(vm.isLineOut, isTrue);
    expect(vm.gain, Gain.low, reason: '旋钮停在设备报的档位');
    expect(vm.canAdjustGain, isFalse);
    vm.setGain(Gain.high);
    expect(service.gainCalls, isEmpty, reason: 'LO 模式下旋钮转不动');

    vm.setLoMode(false);
    expect(service.loModeCalls, [true, false]);
    vm.dispose();
    service.dispose();
  });

  group('D-03 低电量', () {
    const low = DeviceState(gain: Gain.mid, volume: 50, isMuted: false, isLowBattery: true);

    test('设备报低电量：卡片图标 + 顶部横幅；恢复正常后图标和横幅都消失', () async {
      final service = _RecordingDeviceService();
      final vm = DeviceViewModel(service);
      expect(vm.isLowBattery, isFalse);
      expect(vm.showLowBatteryBanner, isFalse);

      service.push(low);
      await Future<void>.delayed(Duration.zero);
      expect(vm.isLowBattery, isTrue);
      expect(vm.showLowBatteryBanner, isTrue);
      expect(DeviceViewModel.lowBatteryMessage, '设备电量低，请及时充电');

      service.push(low.copyWith(isLowBattery: false));
      await Future<void>.delayed(Duration.zero);
      expect(vm.isLowBattery, isFalse);
      expect(vm.showLowBatteryBanner, isFalse);
      vm.dispose();
      service.dispose();
    });

    test('同一次连接只弹一次横幅：关掉、恢复后再报低电量都不再弹，图标照常显示', () async {
      final service = _RecordingDeviceService();
      final vm = DeviceViewModel(service);

      service.push(low);
      await Future<void>.delayed(Duration.zero);
      expect(vm.showLowBatteryBanner, isTrue);
      vm.dismissLowBatteryBanner();
      expect(vm.showLowBatteryBanner, isFalse);

      // 设备又上报了一次（例如按了音量键），仍是低电量：不再弹。
      service.push(low.copyWith(volume: 60));
      await Future<void>.delayed(Duration.zero);
      expect(vm.showLowBatteryBanner, isFalse);
      expect(vm.isLowBattery, isTrue);

      // 恢复正常后又变成低电量：同一次连接，不再弹；图标重新出现。
      service.push(low.copyWith(isLowBattery: false));
      await Future<void>.delayed(Duration.zero);
      service.push(low);
      await Future<void>.delayed(Duration.zero);
      expect(vm.showLowBatteryBanner, isFalse);
      expect(vm.isLowBattery, isTrue);
      vm.dispose();
      service.dispose();
    });

    test('断开重连后再报低电量：横幅再弹一次；离线时不显示图标', () async {
      final service = _RecordingDeviceService();
      final vm = DeviceViewModel(service);
      service.push(low);
      await Future<void>.delayed(Duration.zero);
      vm.dismissLowBatteryBanner();

      service.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      expect(vm.isLowBattery, isFalse, reason: '离线时电量未知');
      expect(vm.showLowBatteryBanner, isFalse);

      service.setOnline(true);
      service.push(low);
      await Future<void>.delayed(Duration.zero);
      expect(vm.isLowBattery, isTrue);
      expect(vm.showLowBatteryBanner, isTrue);
      vm.dispose();
      service.dispose();
    });

    test('启动时设备已经是低电量：直接弹横幅', () {
      final service = _RecordingDeviceService(state: low);
      final vm = DeviceViewModel(service);
      expect(vm.isLowBattery, isTrue);
      expect(vm.showLowBatteryBanner, isTrue);
      vm.dispose();
      service.dispose();
    });
  });
}

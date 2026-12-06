import 'dart:async';

import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/nearby_device.dart';
import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/models/output_target.dart';
import 'package:bt_remote/services/device_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只记录调用、不自动回传的假 Service。
class _RecordingDeviceService implements DeviceService {
  final volumeCalls = <int>[];
  final outputTargetCalls = <OutputTarget>[];
  final _state = StreamController<DeviceState>.broadcast();

  void push(DeviceState s) => _state.add(s);

  @override
  List<Device> get devices => const [
        Device(id: 'a', name: 'A', isOnline: true),
        Device(id: 'b', name: 'B', isOnline: false),
      ];

  @override
  Device? get currentDevice => devices.first;

  @override
  DeviceState get state => const DeviceState.initial();

  @override
  Stream<List<Device>> get devicesStream => const Stream.empty();

  @override
  Stream<Device?> get currentDeviceStream => const Stream.empty();

  @override
  Stream<DeviceState> get stateStream => _state.stream;

  @override
  BluetoothStatus get bluetoothStatus => BluetoothStatus.ready;

  @override
  Stream<BluetoothStatus> get bluetoothStatusStream => const Stream.empty();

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
  Future<void> setOutputMode(OutputMode mode) async {}

  @override
  Future<void> renameDevice(String deviceId, String? localName) async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setVolume(int volume) async => volumeCalls.add(volume);

  @override
  Future<void> setOutputTarget(OutputTarget target) async => outputTargetCalls.add(target);

  @override
  void dispose() => _state.close();
}

void main() {
  testWidgets('拖动音量：硬件音量变了才发，每 100ms 最多一次，松手再发最终值',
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

    service.push(const DeviceState(outputMode: OutputMode.mid, volume: 72, isMuted: false));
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
    expect(service.volumeCalls, [52, 51, 51], reason: '松手总是再发一次最终值');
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

  testWidgets('LO 输出：音量固定显示 100，不能调，也不下发 SET_VOLUME；切回后显示设备原来的音量',
      (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);
    const lo = DeviceState(outputMode: OutputMode.lineOut, volume: 30, isMuted: false);

    // 拖到一半时设备切到了 LO：这次拖动作废。
    vm.onVolumeChangeStart(50);
    vm.onVolumeChanged(60);
    expect(service.volumeCalls, [60]);
    service.push(lo);
    await tester.pump();
    expect(vm.isVolumeFixed, isTrue);
    expect(vm.canAdjustVolume, isFalse);
    expect(vm.volume, 100);
    expect(vm.sliderVolume, 100);
    vm.onVolumeChanged(70);
    vm.onVolumeChangeEnd(70);
    await tester.pump(DeviceViewModel.volumeThrottle);

    // LO 下点按、拖动都不起作用。
    vm.onVolumeChangeStart(100);
    vm.onVolumeChanged(40);
    vm.onVolumeChangeEnd(40);
    await tester.pump(const Duration(seconds: 1));
    expect(service.volumeCalls, [60]);
    expect(vm.volume, 100);
    expect(vm.sliderVolume, 100);

    // 切回增益档：显示设备里原来的音量，又能调了。
    service.push(lo.copyWith(outputMode: OutputMode.high));
    await tester.pump();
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

  test('切换输出方式（USB / 蓝牙）：下发给设备，界面等回传', () async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    expect(vm.outputTarget, OutputTarget.usb);
    vm.setOutputTarget(OutputTarget.bluetooth);
    expect(service.outputTargetCalls, [OutputTarget.bluetooth]);
    expect(vm.outputTarget, OutputTarget.usb, reason: '设备还没回传');

    service.push(const DeviceState.initial().copyWith(outputTarget: OutputTarget.bluetooth));
    await Future<void>.delayed(Duration.zero);
    expect(vm.outputTarget, OutputTarget.bluetooth);

    vm.setOutputTarget(OutputTarget.bluetooth);
    expect(service.outputTargetCalls, hasLength(1), reason: '和当前一样时不发');

    vm.dispose();
    service.dispose();
  });
}

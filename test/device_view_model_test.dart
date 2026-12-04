import 'dart:async';

import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/services/device_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只记录调用、不自动回传的假 Service。
class _RecordingDeviceService implements DeviceService {
  final volumeCalls = <int>[];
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
  Future<void> selectDevice(String deviceId) async {}

  @override
  Future<void> setOutputMode(OutputMode mode) async {}

  @override
  Future<void> renameDevice(String deviceId, String? localName) async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setVolume(int volume) async => volumeCalls.add(volume);

  @override
  void dispose() => _state.close();
}

void main() {
  testWidgets('拖动音量时每 100ms 最多调用一次 setVolume，松手再发最终值',
      (tester) async {
    final service = _RecordingDeviceService();
    final vm = DeviceViewModel(service);

    vm.onVolumeChangeStart(50);
    for (var v = 51; v <= 60; v++) {
      vm.onVolumeChanged(v.toDouble());
    }
    expect(service.volumeCalls, [51], reason: '第一次立即发出，其余进入节流');
    expect(vm.sliderVolume, 60, reason: '滑块圆点跟手');
    expect(vm.volume, 50, reason: '数值仍以设备回传为准');

    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [51, 60], reason: '节流窗口结束时补发最新值');

    vm.onVolumeChanged(70);
    vm.onVolumeChangeEnd(72);
    expect(service.volumeCalls, [51, 60, 72]);

    service.push(const DeviceState(outputMode: OutputMode.mid, volume: 72, isMuted: false));
    await tester.pump();
    expect(vm.volume, 72);
    expect(vm.sliderVolume, 72);

    await tester.pump(const Duration(seconds: 1));
    expect(service.volumeCalls, [51, 60, 72], reason: '松手后不再有排队的调用');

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
}

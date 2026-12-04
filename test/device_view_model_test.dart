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
  final modeCalls = <OutputMode>[];
  final renameCalls = <(String, String?)>[];
  final _state = StreamController<DeviceState>.broadcast();
  final _current = StreamController<Device?>.broadcast();

  /// setOutputMode 时像设备一样回传新状态。null 表示不回传。
  /// [echoAfterCall] 为 true 时先完成调用、再回传（真实 BLE 可能是这个顺序）。
  DeviceState? Function(OutputMode mode)? echo;
  bool echoAfterCall = false;

  /// 下一次 setOutputMode 失败（例如超时）。
  bool failNext = false;

  void push(DeviceState s) => _state.add(s);

  void switchTo(Device d) => _current.add(d);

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
  Stream<Device?> get currentDeviceStream => _current.stream;

  @override
  Stream<DeviceState> get stateStream => _state.stream;

  @override
  Future<void> selectDevice(String deviceId) async {}

  @override
  Future<void> setOutputMode(OutputMode mode) async {
    modeCalls.add(mode);
    if (failNext) {
      failNext = false;
      throw TimeoutException('no ack');
    }
    final next = echo?.call(mode);
    if (next == null) return;
    if (echoAfterCall) {
      Timer(const Duration(milliseconds: 10), () => push(next));
    } else {
      push(next);
    }
  }

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> setVolume(int volume) async => volumeCalls.add(volume);

  @override
  Future<void> renameDevice(String deviceId, String? localName) async =>
      renameCalls.add((deviceId, localName));

  @override
  void dispose() {
    _state.close();
    _current.close();
  }
}

DeviceState _s(OutputMode mode, {int volume = 8}) =>
    DeviceState(outputMode: mode, volume: volume, isMuted: false);

void main() {
  late _RecordingDeviceService service;
  late DeviceViewModel vm;

  setUp(() {
    service = _RecordingDeviceService();
    vm = DeviceViewModel(service);
  });

  tearDown(() {
    vm.dispose();
    service.dispose();
  });

  testWidgets('拖动音量：只有级数变化才发，每 100ms 最多一次，松手再发最终值',
      (tester) async {
    vm.onVolumeChangeStart(8);
    for (var v = 9; v <= 12; v++) {
      vm.onVolumeChanged(v.toDouble());
    }
    expect(service.volumeCalls, [9], reason: '第一次立即发出，其余进入节流');
    expect(vm.sliderVolume, 12, reason: '刻度窗指针跟手');
    expect(vm.volume, 8, reason: '数值仍以设备回传为准');

    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [9, 12], reason: '节流窗口结束时补发最新值');

    vm.onVolumeChanged(12); // 级数没变
    await tester.pump(DeviceViewModel.volumeThrottle);
    expect(service.volumeCalls, [9, 12], reason: '级数没变不发');

    vm.onVolumeChanged(13);
    vm.onVolumeChangeEnd(14);
    expect(service.volumeCalls, [9, 12, 13, 14]);

    service.push(_s(OutputMode.mid, volume: 14));
    await tester.pump();
    expect(vm.volume, 14);
    expect(vm.sliderVolume, 14);

    await tester.pump(const Duration(seconds: 1));
    expect(service.volumeCalls, [9, 12, 13, 14], reason: '松手后不再有排队的调用');
  });

  test('音量按 0–16 级取整并限制范围', () {
    vm.onVolumeChangeStart(8);
    vm.onVolumeChanged(30);
    expect(vm.sliderVolume, 16);
    vm.onVolumeChangeEnd(-3);
    expect(service.volumeCalls.last, 0);
  });

  test('设备列表在线在前、离线在后', () {
    expect(vm.devices.map((d) => d.isOnline), [true, false]);
  });

  test('旋钮四档：转到哪一档就发哪种模式', () async {
    for (final m in OutputMode.values) {
      await vm.setOutputMode(m);
    }
    expect(service.modeCalls, OutputMode.values);
  });

  group('高增益提示', () {
    // 提示的计时器在 Stream 回调里创建，跑在订阅时的 zone 里：
    // 要在测试体内（假时钟）新建 ViewModel，setUp 里建的用的是真实时钟。
    late DeviceState current;

    Future<void> start(WidgetTester tester, OutputMode mode) async {
      vm.dispose();
      service.echo = (m) => current = _s(m);
      current = _s(mode);
      vm = DeviceViewModel(service);
      service.push(current);
      await tester.pump();
      expect(vm.outputMode, mode);
    }

    /// 用户在 App 里转到 [to]，等设备回传。
    Future<void> turn(WidgetTester tester, OutputMode to) async {
      await vm.setOutputMode(to);
      await tester.pump(const Duration(milliseconds: 20));
      expect(vm.outputMode, to);
    }

    for (final (from, to) in [
      (OutputMode.low, OutputMode.mid),
      (OutputMode.mid, OutputMode.high),
      (OutputMode.low, OutputMode.high),
    ]) {
      testWidgets('App 里 ${from.label}→${to.label}：提示 2 秒后消失', (tester) async {
        await start(tester, from);
        await turn(tester, to);
        expect(vm.showHighGainHint, isTrue);

        await tester.pump(DeviceViewModel.highGainHintDuration);
        expect(vm.showHighGainHint, isFalse);
      });
    }

    testWidgets('先完成调用、后回传状态时也提示', (tester) async {
      await start(tester, OutputMode.low);
      service.echoAfterCall = true;
      await turn(tester, OutputMode.high);
      expect(vm.showHighGainHint, isTrue);
      await tester.pump(DeviceViewModel.highGainHintDuration);
    });

    for (final (from, to) in [
      (OutputMode.high, OutputMode.mid),
      (OutputMode.high, OutputMode.lineOut),
      (OutputMode.low, OutputMode.lineOut),
      (OutputMode.lineOut, OutputMode.high),
      (OutputMode.lineOut, OutputMode.low),
    ]) {
      testWidgets('App 里 ${from.label}→${to.label}：不提示', (tester) async {
        await start(tester, from);
        await turn(tester, to);
        expect(vm.showHighGainHint, isFalse);
      });
    }

    testWidgets('设备按键调高增益（NOTIFY_STATE）：不提示', (tester) async {
      await start(tester, OutputMode.low);
      service.push(_s(OutputMode.high));
      await tester.pump();
      expect(vm.outputMode, OutputMode.high);
      expect(vm.showHighGainHint, isFalse);
    });

    testWidgets('切换到增益更高的设备：不提示', (tester) async {
      await start(tester, OutputMode.low);
      service.switchTo(const Device(id: 'c', name: 'C', isOnline: true));
      service.push(_s(OutputMode.high));
      await tester.pump();
      expect(vm.showHighGainHint, isFalse);
    });

    testWidgets('调用失败不提示，之后设备按键切到同一档也不提示', (tester) async {
      await start(tester, OutputMode.low);
      service.echo = (_) => null;
      service.failNext = true;
      await vm.setOutputMode(OutputMode.high);
      await tester.pump();
      expect(vm.showHighGainHint, isFalse);

      service.push(_s(OutputMode.high));
      await tester.pump();
      expect(vm.showHighGainHint, isFalse);
    });

    testWidgets('等回传期间先收到别的状态：这次操作不再提示', (tester) async {
      await start(tester, OutputMode.low);
      service.echo = (_) => null; // 设备没回传
      await vm.setOutputMode(OutputMode.high);
      service.push(_s(OutputMode.low, volume: 9)); // 例如按键改了音量
      await tester.pump();
      service.push(_s(OutputMode.high)); // 之后按键切到 H
      await tester.pump();
      expect(vm.showHighGainHint, isFalse);
    });
  });

  test('重命名：去掉首尾空白，空白名称当作清除', () async {
    await vm.renameDevice('a', '  客厅  ');
    await vm.renameDevice('a', '   ');
    expect(service.renameCalls, [('a', '客厅'), ('a', null)]);
  });
}

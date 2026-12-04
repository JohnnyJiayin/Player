import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/services/device_name_store.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/services/volume_scale.dart';
import 'package:flutter_test/flutter_test.dart';

const dev1 = 'C0:49:EF:00:00:01';
const dev2 = 'C0:49:EF:00:00:02';

void main() {
  group('VolumeScale（界面 0–100 ↔ 硬件 0–16 级）', () {
    test('每 6 个刻度一级，96 是 16 级，97–100 也是 16 级', () {
      expect(VolumeScale.toLevel(0), 0);
      expect(VolumeScale.toLevel(5), 0);
      expect(VolumeScale.toLevel(6), 1);
      expect(VolumeScale.toLevel(50), 8);
      expect(VolumeScale.toLevel(95), 15);
      expect(VolumeScale.toLevel(96), 16);
      for (final v in [97, 98, 99, 100]) {
        expect(VolumeScale.toLevel(v), 16, reason: '$v 和 96 声音一样');
      }
      expect(VolumeScale.toLevel(-3), 0);
      expect(VolumeScale.toLevel(130), 16);
    });

    test('回传的级数和界面当前值同一级时，保留界面的值', () {
      expect(VolumeScale.toUi(8, current: 50), 50);
      expect(VolumeScale.toUi(16, current: 99), 99);
      expect(VolumeScale.toUi(16, current: 96), 96);
    });

    test('级数变了（设备按键）时，界面显示 级数 × 6', () {
      expect(VolumeScale.toUi(9, current: 50), 54);
      expect(VolumeScale.toUi(15, current: 99), 90);
      expect(VolumeScale.toUi(16), 96);
      expect(VolumeScale.toUi(0), 0);
    });
  });

  group('MockDeviceService', () {
    late MockDeviceService service;

    setUp(() => service = MockDeviceService(responseDelay: Duration.zero));
    tearDown(() => service.dispose());

    test('界面音量 0–100 原样回传，设备里存的是换算后的级数', () async {
      expect(service.state.volume, 42);
      await service.setVolume(50);
      expect(service.state.volume, 50);
      expect(service.levelOf(dev1), 8);

      await service.setVolume(99);
      expect(service.state.volume, 99, reason: '97–100 用户可以调');
      expect(service.levelOf(dev1), 16, reason: '声音和 96 一样');

      await service.setVolume(130);
      expect(service.state.volume, 100);
      await service.setVolume(-1);
      expect(service.state.volume, 0);
    });

    test('设备按键改了级数：界面显示 级数 × 6', () async {
      await service.setVolume(50);
      final pushed = service.stateStream.first;
      service.pressVolumeButton(10);
      expect((await pushed).volume, 60);
      expect(service.state.volume, 60);
    });

    test('切换输出模式不改变音量', () async {
      await service.setVolume(70);
      await service.setOutputMode(OutputMode.high);
      expect(service.state.outputMode, OutputMode.high);
      expect(service.state.volume, 70);
      await service.setOutputMode(OutputMode.lineOut);
      expect(service.state.volume, 70);
    });

    test('各设备的状态互不影响', () async {
      await service.setOutputMode(OutputMode.lineOut);
      await service.selectDevice(dev2); // H、音量 65
      expect(service.state.outputMode, OutputMode.high);
      expect(service.state.volume, 65);
    });

    test('重命名：保存本地名称，清空后恢复蓝牙名称', () async {
      final names = InMemoryDeviceNameStore();
      final s = MockDeviceService(names: names);
      await s.ready;

      await s.renameDevice(dev1, '  客厅  ');
      expect(s.currentDevice?.displayName, '客厅');
      expect(await names.load(), {dev1: '客厅'});

      await s.renameDevice(dev1, '');
      expect(s.currentDevice?.displayName, 'FORMS');
      expect(await names.load(), isEmpty);
      s.dispose();
    });
  });
}

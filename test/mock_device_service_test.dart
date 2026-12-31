import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/services/device_name_store.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:flutter_test/flutter_test.dart';

const dev1 = 'C0:49:EF:00:00:01';
const dev2 = 'C0:49:EF:00:00:02';

void main() {
  group('MockDeviceService', () {
    late MockDeviceService service;

    setUp(() => service = MockDeviceService(responseDelay: Duration.zero));
    tearDown(() => service.dispose());

    test('界面音量 0–100 原样回传，设备里存的是换算后的硬件音量 0–64', () async {
      expect(service.state.volume, 50);
      expect(service.deviceVolumeOf(dev1), 32, reason: '初始硬件音量 32');

      await service.setVolume(78);
      expect(service.state.volume, 78, reason: '回传 49 和 78 换算一致，保留界面值');
      expect(service.deviceVolumeOf(dev1), 49);

      await service.setVolume(2);
      expect(service.state.volume, 2);
      expect(service.deviceVolumeOf(dev1), 1);

      await service.setVolume(100);
      expect(service.state.volume, 100);
      expect(service.deviceVolumeOf(dev1), 64);

      await service.setVolume(130);
      expect(service.state.volume, 100);
      await service.setVolume(-1);
      expect(service.state.volume, 0);
      expect(service.deviceVolumeOf(dev1), 0);
    });

    test('设备音量键每次 ±4：界面显示 deviceToUi 的结果', () async {
      await service.setVolume(78); // 硬件 49
      final pushed = service.stateStream.first;
      service.pressVolumeKey(up: true);
      expect(service.deviceVolumeOf(dev1), 53);
      expect((await pushed).volume, 83, reason: '53 → ceil(53 / 0.64) = 83');

      service.pressVolumeKey(up: false);
      service.pressVolumeKey(up: false);
      expect(service.deviceVolumeOf(dev1), 45);
      expect(service.state.volume, 71);
    });

    test('设备音量键到 0 / 64 为止', () async {
      await service.setVolume(98); // 硬件 62
      service.pressVolumeKey(up: true);
      expect(service.deviceVolumeOf(dev1), 64);
      expect(service.state.volume, 100);
      service.pressVolumeKey(up: true);
      expect(service.deviceVolumeOf(dev1), 64);

      await service.setVolume(3); // 硬件 1
      service.pressVolumeKey(up: false);
      expect(service.deviceVolumeOf(dev1), 0);
      expect(service.state.volume, 0);
    });

    test('切换增益和 LO 不改变音量；LO 模式下增益档位保留', () async {
      await service.setVolume(70);
      await service.setGain(Gain.high);
      expect(service.state.gain, Gain.high);
      expect(service.state.volume, 70);
      await service.setLoMode(true);
      expect(service.state.isLineOut, isTrue);
      expect(service.state.gain, Gain.high);
      expect(service.state.volume, 70);
      await service.setLoMode(false);
      expect(service.state.isLineOut, isFalse);
    });

    test('切换滤波器只改滤波器', () async {
      final before = service.state;
      await service.setFilter(DigitalFilter.lowDispersionShortDelay);
      expect(service.state, before.copyWith(filter: DigitalFilter.lowDispersionShortDelay));
    });

    test('各设备的状态互不影响', () async {
      await service.setLoMode(true);
      await service.selectDevice(dev2); // H、音量 65
      expect(service.state.gain, Gain.high);
      expect(service.state.isLineOut, isFalse);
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

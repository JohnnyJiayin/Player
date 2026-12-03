import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/services/device_history_store.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/services/shared_prefs_device_history_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final t0 = DateTime.utc(2026, 12, 7, 10);

void main() {
  group('SharedPrefsDeviceHistoryStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('写入后能读出，按最近使用排序，同一序列号只留一条', () async {
      final store = SharedPrefsDeviceHistoryStore();
      await store.upsert(DeviceHistoryEntry(serialNumber: 'A', name: '客厅', lastUsedAt: t0));
      await store.upsert(DeviceHistoryEntry(
          serialNumber: 'B', name: '书房', lastUsedAt: t0.add(const Duration(hours: 1))));
      await store.upsert(DeviceHistoryEntry(
          serialNumber: 'A', name: '客厅2', lastUsedAt: t0.add(const Duration(hours: 2))));

      final list = await store.load();
      expect(list.map((e) => e.serialNumber), ['A', 'B']);
      expect(list.first.name, '客厅2');
    });

    test('重启后保留（新建实例从同一份存储读）', () async {
      await SharedPrefsDeviceHistoryStore()
          .upsert(DeviceHistoryEntry(serialNumber: 'A', name: '客厅', lastUsedAt: t0));

      final reopened = SharedPrefsDeviceHistoryStore();
      expect(await reopened.load(),
          [DeviceHistoryEntry(serialNumber: 'A', name: '客厅', lastUsedAt: t0)]);
    });

    test('存储内容损坏时当作没有记录，坏的单条被跳过', () async {
      SharedPreferences.setMockInitialValues(
          {SharedPrefsDeviceHistoryStore.storageKey: 'not json'});
      expect(await SharedPrefsDeviceHistoryStore().load(), isEmpty);

      SharedPreferences.setMockInitialValues({
        SharedPrefsDeviceHistoryStore.storageKey:
            '[{"serial":"A","name":"x","lastUsedAt":"2026-12-07T10:00:00Z"},{"bad":1}]',
      });
      expect((await SharedPrefsDeviceHistoryStore().load()).single.serialNumber, 'A');
    });
  });

  group('MockDeviceService 和历史设备', () {
    test('启动时当前设备在线，记入历史', () async {
      final history = InMemoryDeviceHistoryStore();
      final service = MockDeviceService(history: history, clock: () => t0);
      await service.ready;
      final list = await history.load();
      expect(list.single.serialNumber, 'BTP-2405-0012');
      expect(list.single.name, 'FORMS');
      expect(list.single.lastUsedAt, t0);
      service.dispose();
    });

    test('切换到在线设备时更新历史；离线设备不记', () async {
      final history = InMemoryDeviceHistoryStore();
      var now = t0;
      final service = MockDeviceService(
          history: history, clock: () => now, responseDelay: Duration.zero);
      await service.ready;

      now = t0.add(const Duration(minutes: 5));
      await service.selectDevice('dev-02');
      await Future<void>.delayed(Duration.zero);
      await service.selectDevice('dev-03'); // 离线
      await Future<void>.delayed(Duration.zero);

      final list = await history.load();
      expect(list.map((e) => e.serialNumber), ['BTP-2411-0387', 'BTP-2405-0012']);
      service.dispose();
    });

    test('启动时从历史补出离线设备', () async {
      final history = InMemoryDeviceHistoryStore([
        DeviceHistoryEntry(serialNumber: 'OLD-1', name: '卧室播放器', lastUsedAt: t0),
        // 已在列表里的设备不重复添加。
        DeviceHistoryEntry(serialNumber: 'BTP-2405-0012', name: 'FORMS', lastUsedAt: t0),
      ]);
      final service = MockDeviceService(history: history);
      final updates = <List<Device>>[];
      final sub = service.devicesStream.listen(updates.add);
      await service.ready;

      final restored = service.devices.where((d) => d.serialNumber == 'OLD-1').single;
      expect(restored.isOnline, isFalse);
      expect(restored.name, '卧室播放器');
      expect(service.devices.where((d) => d.serialNumber == 'BTP-2405-0012'), hasLength(1));
      expect(updates, isNotEmpty);
      await sub.cancel();
      service.dispose();
    });

    test('没有设备、只有历史时，当前设备是最近使用的历史设备（离线）', () async {
      final history = InMemoryDeviceHistoryStore([
        DeviceHistoryEntry(serialNumber: 'OLD-1', name: '旧的', lastUsedAt: t0),
        DeviceHistoryEntry(
            serialNumber: 'OLD-2', name: '新的', lastUsedAt: t0.add(const Duration(days: 1))),
      ]);
      final service = MockDeviceService(devices: const [], history: history);
      expect(service.currentDevice, isNull);
      await service.ready;
      expect(service.currentDevice?.name, '新的');
      expect(service.currentDevice?.isOnline, isFalse);
      service.dispose();
    });

    test('可以指定空的设备列表', () async {
      final service = MockDeviceService(devices: const []);
      await service.ready;
      expect(service.devices, isEmpty);
      expect(service.currentDevice, isNull);
      expect(() => service.setVolume(10), throwsA(anything));
      service.dispose();
    });
  });
}

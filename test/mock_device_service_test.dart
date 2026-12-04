import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/services/device_name_store.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:flutter_test/flutter_test.dart';

const dev1 = 'C0:49:EF:00:00:01';
const dev2 = 'C0:49:EF:00:00:02';

void main() {
  late MockDeviceService service;

  setUp(() => service = MockDeviceService(responseDelay: Duration.zero));
  tearDown(() => service.dispose());

  test('初始音量 8；切换输出模式不改变音量', () async {
    expect(service.state.volume, 8);
    await service.setVolume(11);
    await service.setOutputMode(OutputMode.high);
    expect(service.state.outputMode, OutputMode.high);
    expect(service.state.volume, 11);
    await service.setOutputMode(OutputMode.lineOut);
    expect(service.state.volume, 11);
  });

  test('音量限制在 0–16 级', () async {
    await service.setVolume(99);
    expect(service.state.volume, 16);
    await service.setVolume(-1);
    expect(service.state.volume, 0);
  });

  test('各设备的状态互不影响', () async {
    await service.setOutputMode(OutputMode.lineOut);
    await service.selectDevice(dev2); // H、音量 11
    expect(service.state.outputMode, OutputMode.high);
    expect(service.state.volume, 11);
  });

  test('重命名：列表和当前设备优先显示本地名称，清空后恢复蓝牙名称，并写入存储', () async {
    final names = InMemoryDeviceNameStore();
    final s = MockDeviceService(names: names);
    await s.ready;

    await s.renameDevice(dev1, '  客厅  ');
    expect(s.currentDevice?.displayName, '客厅');
    expect(s.devices.first.name, 'FORMS');
    expect(await names.load(), {dev1: '客厅'});

    await s.renameDevice(dev1, '');
    expect(s.currentDevice?.displayName, 'FORMS');
    expect(await names.load(), isEmpty);
    s.dispose();
  });

  test('启动时从存储读出本地名称', () async {
    final s = MockDeviceService(names: InMemoryDeviceNameStore({dev2: '卧室'}));
    await s.ready;
    expect(s.devices.firstWhere((d) => d.id == dev2).displayName, '卧室');
    s.dispose();
  });
}

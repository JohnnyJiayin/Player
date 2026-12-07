import 'package:bt_remote/models/nearby_device.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/viewmodels/add_device_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MockDeviceService service;
  late AddDeviceViewModel vm;

  setUp(() {
    service = MockDeviceService(
      devices: const [],
      responseDelay: const Duration(milliseconds: 5),
    );
    vm = AddDeviceViewModel(service);
  });

  tearDown(() {
    vm.dispose();
    service.dispose();
  });

  Future<void> scanned() async {
    vm.scan();
    expect(vm.isScanning, isTrue);
    while (vm.isScanning) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  NearbyDevice named(String name) => vm.namedDevices.firstWhere((d) => d.name == name);

  test('搜索：有名称的列出来（FORMS 在前），没名称的单独放、默认收起', () async {
    await scanned();
    expect(vm.namedDevices.map((d) => d.name), ['FORMS', 'Mi Band 7']);
    expect(vm.unnamedDevices, hasLength(1));
    expect(vm.showUnnamed, isFalse);
    vm.toggleUnnamed();
    expect(vm.showUnnamed, isTrue);
  });

  test('选 FORMS：连上，成为当前设备', () async {
    await scanned();
    final message = await vm.add(named('FORMS'));
    expect(message, isNull);
    expect(service.currentDevice?.id, named('FORMS').id);
    expect(vm.isConnecting, isFalse);
  });

  test('选了不是播放器的设备：提示不是 FORMS 播放器', () async {
    await scanned();
    expect(await vm.add(named('Mi Band 7')), AddDeviceViewModel.notSupportedMessage);
    expect(service.currentDevice, isNull);
  });

  test('连接时先停止搜索；连接期间再点别的设备不理会', () async {
    vm.scan();
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final first = vm.add(const NearbyDevice(id: 'C0:49:EF:00:00:09', name: 'FORMS', isPlayer: true));
    expect(vm.isScanning, isFalse);
    expect(vm.connectingId, 'C0:49:EF:00:00:09');
    expect(await vm.add(const NearbyDevice(id: 'x', name: 'x')), isNull);
    expect(await first, isNull);
  });
}

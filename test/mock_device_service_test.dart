import 'package:bt_remote/models/gain_level.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MockDeviceService service;

  setUp(() => service = MockDeviceService(responseDelay: Duration.zero));
  tearDown(() => service.dispose());

  test('每个增益档位各记一个音量，切回来恢复该档的音量', () async {
    // dev-01 初始：M 档、音量 42
    await service.setGain(GainLevel.high);
    expect(service.state.volume, 42, reason: '没记过的档位沿用切档前的音量');
    await service.setVolume(70);
    await service.setGain(GainLevel.mid);
    expect(service.state.volume, 42);
    await service.setGain(GainLevel.high);
    expect(service.state.volume, 70);
  });

  test('音量 97–100 照常保存和回传', () async {
    await service.setVolume(99);
    expect(service.state.volume, 99);
  });

  test('各设备的档位音量互不影响', () async {
    await service.setGain(GainLevel.high);
    await service.setVolume(90);
    await service.selectDevice('dev-02'); // H 档、音量 65
    await service.setGain(GainLevel.low);
    await service.setGain(GainLevel.high);
    expect(service.state.volume, 65);
  });
}

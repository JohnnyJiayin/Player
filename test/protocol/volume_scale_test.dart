import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/volume_scale.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('硬件音量上限是 64', () {
    expect(Protocol.maxVolume, 64);
  });

  group('uiToDevice：界面 0–100 → 硬件 0–64，向下取整', () {
    test('协议里的例子', () {
      expect(uiToDevice(2), 1);
      expect(uiToDevice(78), 49);
      expect(uiToDevice(100), 64);
    });

    test('两端和越界', () {
      expect(uiToDevice(0), 0);
      expect(uiToDevice(1), 0);
      expect(uiToDevice(-5), 0);
      expect(uiToDevice(130), 64);
    });
  });

  group('deviceToUi：硬件 0–64 → 界面 0–100，向上取整', () {
    test('协议里的例子', () {
      expect(deviceToUi(1), 2);
      expect(deviceToUi(50), 79);
      expect(deviceToUi(64), 100);
    });

    test('两端和越界', () {
      expect(deviceToUi(0), 0);
      expect(deviceToUi(-1), 0);
      expect(deviceToUi(65), 100);
    });
  });

  test('任意界面值 0–100：换成硬件值再换回来再下发，硬件值不变', () {
    for (var ui = 0; ui <= 100; ui++) {
      final d = uiToDevice(ui);
      expect(uiToDevice(deviceToUi(d)), d, reason: 'ui=$ui');
    }
  });

  test('任意硬件值 0–64：uiToDevice(deviceToUi(d)) == d', () {
    for (var d = 0; d <= 64; d++) {
      expect(uiToDevice(deviceToUi(d)), d, reason: 'd=$d');
    }
  });

  group('uiForDeviceVolume：回传后界面显示什么', () {
    test('换算后和设备回传相同：保留用户当前的界面值', () {
      expect(uiForDeviceVolume(49, currentUi: 78), 78, reason: '不会跳成 77');
      expect(uiForDeviceVolume(1, currentUi: 2), 2);
      expect(uiForDeviceVolume(0, currentUi: 1), 1);
    });

    test('不同（设备按键改了音量）：显示 deviceToUi(设备值)', () {
      expect(uiForDeviceVolume(53, currentUi: 78), 83);
      expect(uiForDeviceVolume(50, currentUi: 0), 79);
      expect(uiForDeviceVolume(64, currentUi: 90), 100);
    });
  });
}

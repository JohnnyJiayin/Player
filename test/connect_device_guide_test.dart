import 'package:bt_remote/app.dart';
import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/services/device_history_store.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/services/system_settings.dart';
import 'package:bt_remote/widgets/connect_device_guide.dart';
import 'package:bt_remote/widgets/device_card.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSystemSettings implements SystemSettings {
  /// 打开过几次系统蓝牙设置。
  int opened = 0;

  /// 打开过几次本 App 的设置页。
  int appSettingsOpened = 0;

  @override
  Future<void> openBluetoothSettings() async => opened++;

  @override
  Future<void> openAppSettings() async => appSettingsOpened++;
}

Widget _app(MockDeviceService devices, FakeSystemSettings settings) => BtRemoteApp(
      createDeviceService: () => devices,
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: () => settings,
    );

void main() {
  testWidgets('一台设备都没有：控制区换成空状态，“去设置”打开系统设置', (tester) async {
    final settings = FakeSystemSettings();
    await tester.pumpWidget(_app(MockDeviceService(devices: const []), settings));
    await tester.pump();

    expect(find.byType(NoDeviceEmptyState), findsOneWidget);
    expect(find.text(connectDeviceHint), findsOneWidget);
    expect(find.byType(GainKnob), findsNothing);
    expect(find.byType(DeviceCard), findsNothing);

    await tester.tap(find.text('去设置'));
    expect(settings.opened, 1);
  });

  testWidgets('只有历史离线设备：照常显示最近设备（离线），上方有提示条', (tester) async {
    final settings = FakeSystemSettings();
    final service = MockDeviceService(
      devices: const [],
      history: InMemoryDeviceHistoryStore([
        DeviceHistoryEntry(
            deviceId: 'OLD-1', name: '卧室播放器', lastUsedAt: DateTime.utc(2026, 12, 1)),
      ]),
    );
    await tester.pumpWidget(_app(service, settings));
    await tester.pumpAndSettle();

    expect(find.byType(ConnectDeviceBanner), findsOneWidget);
    expect(find.text('卧室播放器'), findsOneWidget);
    expect(find.text('离线'), findsOneWidget);
    expect(find.byType(GainKnob), findsOneWidget);
    // 提示条在设备卡片上方。
    expect(tester.getTopLeft(find.byType(ConnectDeviceBanner)).dy,
        lessThan(tester.getTopLeft(find.byType(DeviceCard)).dy));

    await tester.tap(find.text('去设置'));
    expect(settings.opened, 1);
  });

  testWidgets('设备列表弹层里没有在线设备时也显示提示条', (tester) async {
    final service = MockDeviceService(devices: const [
      Device(id: 'x', name: '书房播放器', isOnline: false),
    ]);
    await tester.pumpWidget(_app(service, FakeSystemSettings()));
    await tester.pump();
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectDeviceBanner), findsNWidgets(2)); // 主页一条，弹层一条
  });

  testWidgets('有在线设备时不显示提示', (tester) async {
    await tester.pumpWidget(_app(MockDeviceService(), FakeSystemSettings()));
    await tester.pump();
    expect(find.byType(ConnectDeviceBanner), findsNothing);
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectDeviceBanner), findsNothing);
  });
}

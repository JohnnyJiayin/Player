import 'package:bt_remote/app.dart';
import 'package:bt_remote/models/device.dart';
import 'package:bt_remote/services/device_history_store.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/services/system_settings.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:bt_remote/views/add_device_page.dart';
import 'package:bt_remote/views/home_page.dart';
import 'package:bt_remote/widgets/connect_device_guide.dart';
import 'package:bt_remote/widgets/device_card.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'chat/fake_chat_files.dart';

class FakeSystemSettings implements SystemSettings {
  /// 打开过几次系统蓝牙设置。
  int opened = 0;

  /// 打开过几次本 App 的设置页。
  int appSettingsOpened = 0;

  @override
  Future<void> openBluetoothSettings() async => opened++;

  @override
  Future<void> openAppSettings() async => appSettingsOpened++;

  /// 打开过的网页。
  final openedUrls = <Uri>[];

  /// openUrl 是否成功（模拟手机上打不开浏览器）。
  bool canOpenUrl = true;

  @override
  Future<bool> openUrl(Uri url) async {
    openedUrls.add(url);
    return canOpenUrl;
  }
}

Widget _app(MockDeviceService devices, FakeSystemSettings settings) => BtRemoteApp(
      createDeviceService: () => devices,
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: () => settings,
      createChatFiles: FakeChatFiles.new,
    );

void main() {
  testWidgets('一台设备都没有：控制区换成空状态，提示打开播放器；App 自己在搜，没有“去设置”', (tester) async {
    final settings = FakeSystemSettings();
    await tester.pumpWidget(_app(MockDeviceService(devices: const []), settings));
    await tester.pump();

    expect(find.byType(NoDeviceEmptyState), findsOneWidget);
    expect(find.text(connectDeviceHint), findsOneWidget);
    expect(find.text('正在搜索，找到后会自动连接；也可以手动添加'), findsOneWidget);
    expect(find.text('去设置'), findsNothing, reason: '不用去系统设置里连接（那里连的是传统蓝牙）');
    expect(find.text(addDeviceLabel), findsOneWidget);
    expect(find.byType(GainKnob), findsNothing);
    expect(find.byType(DeviceCard), findsNothing);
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
    expect(find.text(connectDeviceHint), findsOneWidget);
    expect(find.text('去设置'), findsNothing);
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

  testWidgets('自动连上的设备不是 Forms、已断开：主页提示请连接 Forms', (tester) async {
    final service = MockDeviceService();
    await tester.pumpWidget(_app(service, FakeSystemSettings()));
    await tester.pump();
    service.simulateNotForms('X');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(DeviceViewModel.notFormsMessage), findsOneWidget);
  });

  testWidgets('点主页标题 Audirect 打开官网', (tester) async {
    final settings = FakeSystemSettings();
    await tester.pumpWidget(_app(MockDeviceService(), settings));
    await tester.pump();
    await tester.tap(find.text('Audirect'));
    await tester.pump();
    expect(settings.openedUrls, [Uri.parse('https://www.audirect.cc')]);
    expect(find.text(HomePage.websiteFailedMessage), findsNothing);
  });

  testWidgets('打不开官网时提示', (tester) async {
    final settings = FakeSystemSettings()..canOpenUrl = false;
    await tester.pumpWidget(_app(MockDeviceService(), settings));
    await tester.pump();
    await tester.tap(find.text('Audirect'));
    await tester.pump();
    expect(find.text(HomePage.websiteFailedMessage), findsOneWidget);
  });

  testWidgets('有在线设备时不显示提示', (tester) async {
    await tester.pumpWidget(_app(MockDeviceService(), FakeSystemSettings()));
    await tester.pump();
    expect(find.byType(ConnectDeviceBanner), findsNothing);
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectDeviceBanner), findsNothing);
  });

  testWidgets('添加设备：列出附近设备，FORMS 标为播放器、没名称的收起；选 FORMS 连上后回到主页', (tester) async {
    final service = MockDeviceService(devices: const []);
    await tester.pumpWidget(_app(service, FakeSystemSettings()));
    await tester.pump();

    await tester.tap(find.text(addDeviceLabel));
    await tester.pump(); // 打开页面，开始搜索
    await tester.pump(const Duration(milliseconds: 20)); // 第一帧页面还在 offstage
    expect(find.byType(AddDevicePage), findsOneWidget);
    expect(find.text('正在搜索附近的蓝牙设备…'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400)); // 转场；Mock 扫描 100ms 后完成
    expect(find.text('FORMS'), findsOneWidget);
    expect(find.text('播放器'), findsOneWidget);
    expect(find.text('Mi Band 7'), findsOneWidget);
    expect(find.text('未命名设备'), findsNothing);
    expect(find.text('重新搜索'), findsOneWidget);

    await tester.tap(find.text('显示 1 台没有名称的设备'));
    await tester.pump();
    expect(find.text('未命名设备'), findsOneWidget);

    // 选了不是播放器的：提示，留在本页。
    await tester.tap(find.text('Mi Band 7'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('这台设备不是 Forms 播放器，请连接 Forms'), findsOneWidget);
    expect(find.byType(AddDevicePage), findsOneWidget);

    await tester.tap(find.text('FORMS'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle(); // 返回转场
    expect(find.byType(AddDevicePage), findsNothing);
    expect(find.byType(NoDeviceEmptyState), findsNothing);
    expect(find.text('已连接'), findsOneWidget);
  });

  testWidgets('设备列表弹层：标题栏有“添加设备”，提示条上不重复', (tester) async {
    final service = MockDeviceService(devices: const [
      Device(id: 'x', name: '书房播放器', isOnline: false),
    ]);
    await tester.pumpWidget(_app(service, FakeSystemSettings()));
    await tester.pump();
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text(addDeviceLabel)), findsOneWidget);
    await tester.tap(find.descendant(of: sheet, matching: find.text(addDeviceLabel)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AddDevicePage), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing, reason: '弹层已经关掉');
    await tester.pump(const Duration(milliseconds: 150));
  });
}

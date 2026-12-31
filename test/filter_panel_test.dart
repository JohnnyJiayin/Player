// 主页标题“滤波器”和它从底部弹出的 1–6 档面板。整条链路：界面 → BleDeviceService → 协议 → 模拟设备。

import 'package:bt_remote/app.dart';
import 'package:bt_remote/ble/simulated_ble_central.dart';
import 'package:bt_remote/models/digital_filter.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:bt_remote/services/ble_device_service.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:bt_remote/widgets/filter_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_locale.dart';

import 'chat/fake_chat_files.dart';
import 'connect_device_guide_test.dart' show FakeSystemSettings;

const a = 'C0:49:EF:00:00:01';

void main() {
  setUp(useChineseLocale);

  late SimulatedBleCentral central;
  late SimulatedDsp dsp;

  Future<void> launch(WidgetTester tester) async {
    central = SimulatedBleCentral(latency: const Duration(milliseconds: 10));
    dsp = SimulatedDsp(
      initial: const DeviceStatus(
        gain: Gain.mid,
        volume: 32,
        isMuted: false,
        filter: DigitalFilter.slowRollOff,
      ),
    );
    central.add(SimulatedPeripheral(id: a, dsp: dsp));
    await tester.pumpWidget(BtRemoteApp(
      createDeviceService: () => BleDeviceService(central: central),
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await central.dispose();
    });
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('滤波器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder level(int n) =>
      find.descendant(of: find.byType(FilterPanel), matching: find.text('$n'));
  DigitalFilter selected(WidgetTester tester) =>
      tester.widget<FilterSelector>(find.byType(FilterSelector)).value;

  testWidgets('标题是“滤波器”；点开从底部弹出 1–6 六档，从上到下，每档写明名称，当前档是设备上的',
      (tester) async {
    await launch(tester);
    expect(find.text('Audirect'), findsNothing);
    expect(find.byType(FilterPanel), findsNothing);

    await open(tester);
    // 面板贴着屏幕底部，在标题栏下方很远。
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getRect(find.byType(FilterSelector)).bottom, greaterThan(screen.height - 60));
    for (var n = 1; n <= 6; n++) {
      expect(level(n), findsOneWidget);
      final f = DigitalFilter.values[n - 1];
      final label = find.descendant(of: find.byType(FilterPanel), matching: find.text(f.label));
      expect(label, findsOneWidget);
      expect(tester.getCenter(label).dy, closeTo(tester.getCenter(level(n)).dy, 20));
      if (n > 1) {
        expect(tester.getCenter(level(n)).dy, greaterThan(tester.getCenter(level(n - 1)).dy));
      }
    }
    expect(level(7), findsNothing);
    expect(selected(tester), DigitalFilter.slowRollOff);
  });

  testWidgets('1–6 依次下发 00–05，以设备应答为准，面板不关；点名称也能选；点外面关闭', (tester) async {
    await launch(tester);
    await open(tester);
    for (final n in [1, 2, 3, 4, 5, 6]) {
      await tester.tap(level(n));
      await tester.pump(const Duration(milliseconds: 100));
      expect(dsp.received.last.cmd, Cmd.setFilter);
      expect(dsp.received.last.payload, [n - 1]);
      expect(selected(tester), DigitalFilter.values[n - 1]);
    }
    await tester.tap(find.text(DigitalFilter.sharpRollOff.label));
    await tester.pump(const Duration(milliseconds: 100));
    expect(dsp.received.last.payload, [0]);
    expect(selected(tester), DigitalFilter.sharpRollOff);

    await tester.tapAt(const Offset(400, 80));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(FilterPanel), findsNothing);
  });

  testWidgets('设备拒绝：停在原来的档，提示设置失败', (tester) async {
    await launch(tester);
    await open(tester);
    dsp.injectStatus(ProtocolStatus.outOfRange);
    await tester.tap(level(5));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(selected(tester), DigitalFilter.slowRollOff);
    // 提示在面板正上方，没有被盖住。
    final snack = find.descendant(of: find.byType(FilterPanel), matching: find.byType(SnackBar));
    expect(find.descendant(of: snack, matching: find.text(DeviceViewModel.commandFailedMessage)),
        findsOneWidget);
    expect(tester.getBottomLeft(snack).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(FilterSelector)).dy));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('面板开着时设备离线：不能选，点击提示设备已离线', (tester) async {
    await launch(tester);
    await open(tester);
    central.powerOff(a);
    await tester.pump(const Duration(milliseconds: 100));
    final sent = dsp.received.length;
    await tester.tap(level(5), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.descendant(of: find.byType(FilterPanel), matching: find.text('设备已离线')),
        findsOneWidget);
    expect(dsp.received, hasLength(sent));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('320 宽的小屏放得下', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await launch(tester);
    await open(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(level(1)).left, greaterThan(0));
    expect(tester.getRect(find.text(DigitalFilter.lowDispersionShortDelay.label)).right,
        lessThan(320));
    // 测试字体每个字符都是 1em 宽，名称会折成好几行，面板放不下时可以滚动看到第 6 档。
    await tester.ensureVisible(level(6));
    await tester.pumpAndSettle();
    expect(tester.getRect(level(6)).bottom, lessThan(568));
    expect(tester.takeException(), isNull);
  });
}

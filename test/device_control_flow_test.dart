// 整条链路的界面测试：界面 → DeviceViewModel → BleDeviceService → BLE 透传 → 控制协议 → 模拟设备。
// 和真机跑的是同一套代码，只有最底下的手机蓝牙换成了 SimulatedBleCentral。

import 'package:bt_remote/app.dart';
import 'package:bt_remote/ble/ble_central.dart';
import 'package:bt_remote/ble/simulated_ble_central.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/protocol/messages.dart';
import 'package:bt_remote/protocol/protocol_constants.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';
import 'package:bt_remote/services/ble_device_service.dart';
import 'package:bt_remote/services/device_history_store.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:bt_remote/widgets/connect_device_guide.dart';
import 'package:bt_remote/widgets/device_problem_notice.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:bt_remote/widgets/radio_dial_volume.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_locale.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;
import 'chat/fake_chat_files.dart';

const a = 'C0:49:EF:00:00:01';
const b = 'C0:49:EF:00:00:02';

void main() {
  setUp(useChineseLocale);

  late SimulatedBleCentral central;
  late FakeSystemSettings settings;

  setUp(() {
    central = SimulatedBleCentral(latency: const Duration(milliseconds: 10));
    settings = FakeSystemSettings();
  });

  /// 启动 App，等第一轮找设备结束。测试结束时卸载界面并关掉模拟器，不留定时器。
  Future<void> launch(WidgetTester tester, {DeviceHistoryStore? history}) async {
    await tester.pumpWidget(BtRemoteApp(
      createDeviceService: () => BleDeviceService(central: central, history: history),
      createAuthService: MockAuthService.new,
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: () => settings,
      createChatFiles: FakeChatFiles.new,
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await central.dispose();
    });
    await tester.pump(const Duration(milliseconds: 500));
  }

  bool muted(WidgetTester tester) => tester.widget<MuteSwitch>(find.byType(MuteSwitch)).value;
  int knobIndex(WidgetTester tester) =>
      tester.widget<GainKnob>(find.byType(GainKnob)).selectedIndex;
  SimulatedDsp dsp(String id) => central.peripheral(id).dsp;

  testWidgets('D-01 / C-01：启动后自动识别系统已连接的 FORMS，显示设备上的状态', (tester) async {
    central
      ..add(SimulatedPeripheral(
        id: a,
        dsp: SimulatedDsp(
          initial: const DeviceStatus(gain: Gain.high, volume: 64, isMuted: false),
        ),
      ))
      ..add(SimulatedPeripheral(id: 'F4:4E:FD:12:34:56', name: 'BT05'));
    await launch(tester);

    expect(find.text('FORMS'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    expect(knobIndex(tester), Gain.high.index);
    expect(find.text('100'), findsOneWidget, reason: '硬件 64 → 界面 100');
    expect(muted(tester), isFalse);

    // 别家的蓝牙设备不出现在设备列表里。
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.text('BT05'), findsNothing);
    expect(find.text('在线'), findsOneWidget);
  });

  testWidgets('C-04：USB 模式 + LO 模式下也能静音、取消静音', (tester) async {
    central.add(SimulatedPeripheral(
        id: a,
        dsp: SimulatedDsp(
            initial: const DeviceStatus(
                gain: Gain.mid, volume: 32, isMuted: false, workMode: WorkMode.usb, isLineOut: true))));
    await launch(tester);
    expect(muted(tester), isFalse);

    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(dsp(a).received.last.cmd, Cmd.setMute);
    expect(dsp(a).status.isMuted, isTrue);
    expect(muted(tester), isTrue);

    await tester.tap(find.byIcon(Icons.volume_up_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(dsp(a).status.isMuted, isFalse);
    expect(muted(tester), isFalse);
    expect(dsp(a).status.isLineOut, isTrue, reason: '静音不改变 LO 模式');
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('C-04：点静音 → 设备执行 → 界面显示 MUTE；设备上再按一次静音键，界面跟着恢复',
      (tester) async {
    central.add(SimulatedPeripheral(id: a));
    await launch(tester);

    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();
    expect(muted(tester), isFalse, reason: '设备还没回传');
    await tester.pump(const Duration(milliseconds: 100));
    expect(muted(tester), isTrue);
    expect(find.text('MUTE'), findsOneWidget);
    expect(dsp(a).status.isMuted, isTrue);

    dsp(a).pressButtons(muted: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(muted(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 400)); // 等 MUTE 字样的切换动画结束
    expect(find.text('MUTE'), findsNothing);
  });

  testWidgets('C-03：拖动音量，设备收到换算后的硬件音量，数字以设备回传为准', (tester) async {
    central.add(SimulatedPeripheral(id: a));
    await launch(tester);
    expect(find.text('50'), findsOneWidget);

    final dial = find.byType(RadioDialVolume);
    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(dial).width);
    await tester.drag(dial, Offset(-ppu * 28, 0)); // 50 → 78
    await tester.pump(const Duration(milliseconds: 200));

    expect(dsp(a).status.volume, 49, reason: '78 × 0.64 向下取整');
    expect(find.text('78'), findsOneWidget);

    dsp(a).pressVolumeKey(up: true); // 设备按键：49 → 53
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('83'), findsOneWidget, reason: '53 ÷ 0.64 向上取整');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('C-06：指令 2 秒没应答 → 界面保持设备当前值，提示“设置失败，请重试”', (tester) async {
    central.add(SimulatedPeripheral(id: a));
    await launch(tester);
    // 应答一直丢：设置指令和之后补读状态的指令都收不到应答。
    dsp(a).dropReplies(times: 2);

    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump(const Duration(milliseconds: 1900));
    expect(find.text(DeviceViewModel.commandFailedMessage), findsNothing, reason: '还没到 2 秒');

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text(DeviceViewModel.commandFailedMessage), findsOneWidget);
    expect(muted(tester), isFalse, reason: '界面是设备上一次回传的值');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('D-02 / C-07 / N-03：设备断开 → 2 秒内显示离线、控件置灰、点击提示；重新开机后自动恢复',
      (tester) async {
    central.add(SimulatedPeripheral(id: a));
    await launch(tester);
    expect(find.text('已连接'), findsOneWidget);

    central.powerOff(a);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('离线'), findsOneWidget);
    expect(find.text('FORMS'), findsOneWidget, reason: 'D-04：离线时仍显示这台设备');
    expect(find.byType(ConnectDeviceBanner), findsOneWidget);
    expect(tester.widget<GainKnob>(find.byType(GainKnob)).enabled, isFalse);

    await tester.tap(find.byIcon(Icons.volume_off_rounded), warnIfMissed: false);
    await tester.pump();
    expect(find.text('设备已离线'), findsOneWidget);
    expect(dsp(a).status.isMuted, isFalse);

    central.powerOn(a);
    await tester.pump(const Duration(seconds: 3)); // 不用手动刷新
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已连接'), findsOneWidget);
    expect(tester.widget<GainKnob>(find.byType(GainKnob)).enabled, isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('D-04 / D-05：默认显示最近使用的设备；在设备列表里切换，主页显示那台设备的状态',
      (tester) async {
    final history = InMemoryDeviceHistoryStore([
      DeviceHistoryEntry(deviceId: b, name: 'FORMS', lastUsedAt: DateTime(2026, 12, 3)),
      DeviceHistoryEntry(deviceId: 'OLD', name: '旧播放器', lastUsedAt: DateTime(2026, 11, 1)),
    ]);
    central
      ..add(SimulatedPeripheral(id: a))
      ..add(SimulatedPeripheral(
        id: b,
        dsp: SimulatedDsp(
          initial: const DeviceStatus(
              gain: Gain.low, isLineOut: true, volume: 16, isMuted: true),
        ),
      ));
    await launch(tester, history: history);

    // 最近使用的是 b：LO 模式，旋钮置灰，停在设备报的档位 L。
    expect(knobIndex(tester), Gain.low.index);
    expect(tester.widget<GainKnob>(find.byType(GainKnob)).enabled, isFalse);
    expect(muted(tester), isTrue);

    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.text('在线'), findsNWidgets(2));
    expect(find.text('旧播放器'), findsOneWidget);

    // 在线的排前面：b（历史里最近）、a，然后是离线的。点第二台在线设备。
    await tester.tap(find.text('FORMS').at(2)); // 第 0 个是主页卡片上的
    await tester.pumpAndSettle();
    expect(knobIndex(tester), Gain.mid.index);
    expect(tester.widget<GainKnob>(find.byType(GainKnob)).enabled, isTrue);
    expect(muted(tester), isFalse);
    expect(find.text('50'), findsOneWidget);

    // 切到离线的历史设备：显示离线。
    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧播放器'));
    await tester.pumpAndSettle();
    expect(find.text('旧播放器'), findsOneWidget);
    expect(find.text('离线'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('旧固件（不应答）：检验不通过，断开，提示请连接 Forms；不显示设备，也不提示升级固件', (tester) async {
    central.add(SimulatedPeripheral(id: a, dsp: SimulatedDsp(legacyFirmware: true)));
    await launch(tester);
    // GET_DEVICE_INFO 等 2 秒没应答，断开后提示
    for (var i = 0; i < 40 && find.text(DeviceViewModel.notFormsMessage).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text(DeviceViewModel.notFormsMessage), findsOneWidget);
    expect(find.byType(NoDeviceEmptyState), findsOneWidget, reason: '和没找到设备一样');
    expect(find.byType(DeviceProblemNotice), findsNothing);
    expect(find.textContaining('升级固件'), findsNothing);
    expect(find.text('USB 升级教程'), findsNothing);
    expect(find.byType(GainKnob), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('#74：播放器只在广播（BLE 没被系统连上）→ App 扫描到 FORMS 自动连上，全程没有扫描页',
      (tester) async {
    central.add(SimulatedPeripheral(id: a, systemConnected: false));
    await launch(tester);

    expect(central.scanCount, 1);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.byType(GainKnob), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
  });

  testWidgets('扫描超时也没找到：显示未连接引导；蓝牙关闭、没有权限时提示不同', (tester) async {
    await launch(tester);
    await tester.pump(const Duration(seconds: 11));

    expect(find.byType(NoDeviceEmptyState), findsOneWidget);
    expect(find.text(connectDeviceHint), findsOneWidget);
    expect(find.text('去设置'), findsNothing, reason: 'App 自己在扫描，不用去系统设置里连');

    central.setAdapterState(BleAdapterState.off);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(bluetoothOffHint), findsOneWidget);
    await tester.tap(find.text('去设置'));
    expect(settings.opened, 1, reason: '蓝牙关着时去系统蓝牙设置打开');

    central.setAdapterState(BleAdapterState.unauthorized);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(bluetoothUnauthorizedHint), findsOneWidget);
    await tester.tap(find.text('去设置'));
    expect(settings.appSettingsOpened, 1, reason: '没权限时去的是本 App 的设置页');
  });

  testWidgets('D-01：App 退到后台再回到前台时重新找设备', (tester) async {
    await launch(tester);
    await tester.pump(const Duration(seconds: 11));
    expect(find.byType(NoDeviceEmptyState), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 1));
    final scansBefore = central.scanCount;

    central.add(SimulatedPeripheral(id: a, systemConnected: false)); // App 在后台时播放器开机，在广播
    await tester.pump(const Duration(seconds: 30));
    expect(find.byType(NoDeviceEmptyState), findsOneWidget, reason: '后台不查找');
    expect(central.scanCount, scansBefore, reason: '后台不扫描');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已连接'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}

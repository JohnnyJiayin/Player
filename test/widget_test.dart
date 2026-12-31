import 'package:bt_remote/app.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/eq_settings.dart';
import 'package:bt_remote/models/gain.dart';
import 'package:bt_remote/models/work_mode.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/theme/app_theme.dart';
import 'package:bt_remote/views/home_page.dart';
import 'package:bt_remote/widgets/device_card.dart';
import 'package:bt_remote/widgets/eq_panel.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:bt_remote/widgets/lo_mode_switch.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:bt_remote/widgets/low_battery.dart';
import 'package:bt_remote/widgets/radio_dial_volume.dart';
import 'package:bt_remote/widgets/work_mode_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_locale.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;
import 'chat/fake_chat_files.dart';

/// 旋钮下方的 LO 圆形按钮：按一下开，再按一下关。
final loButton = find.byType(LoModeSwitch);

Widget _app({MockDeviceService Function()? device, bool showEq = false}) => BtRemoteApp(
      showEq: showEq,
      createDeviceService: device ?? MockDeviceService.new,
      // 聊天需要登录（L-01），这里的聊天用例都从已登录开始。
      createAuthService: () => MockAuthService(initialUser: MockAuthService.demoUser),
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
      createChatFiles: FakeChatFiles.new,
    );

void main() {
  setUp(useChineseLocale);

  testWidgets('主页显示当前设备和控件', (tester) async {
    await tester.pumpWidget(_app());

    expect(find.text('FORMS'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.byType(MuteSwitch), findsOneWidget);
    expect(find.text('LO'), findsOneWidget, reason: '旋钮下方的 LO 圆形按钮');
    expect(find.byType(RadioDialVolume), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(find.text('增益'), findsNothing);
    expect(find.text('USB'), findsOneWidget);
    expect(find.text('蓝牙'), findsOneWidget);
  });

  testWidgets('C-08 工作模式开关：“蓝牙 | USB”，在旋钮上方，以 Service 回传为准（延迟 100ms）',
      (tester) async {
    await tester.pumpWidget(_app());

    WorkMode mode() => tester.widget<WorkModeSwitch>(find.byType(WorkModeSwitch)).value;
    expect(mode(), WorkMode.usb);

    // 蓝牙在左、USB 在右；整个开关在旋钮上方（sprint-2 时 USB / 蓝牙按钮的位置）。
    final bt = tester.getCenter(find.text('蓝牙'));
    final usb = tester.getCenter(find.text('USB'));
    expect(bt.dx, lessThan(usb.dx));
    expect(tester.getRect(find.byType(WorkModeSwitch)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(GainKnob)).top));

    await tester.tap(find.text('蓝牙'));
    await tester.pump();
    expect(mode(), WorkMode.usb, reason: '设备还没回传');
    await tester.pump(const Duration(milliseconds: 120));
    expect(mode(), WorkMode.bluetooth);

    await tester.tap(find.text('USB'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(mode(), WorkMode.usb);
  });

  testWidgets('C-08 设备上切换工作模式：开关跟着变', (tester) async {
    late MockDeviceService service;
    await tester.pumpWidget(_app(device: () => service = MockDeviceService()));
    service.switchWorkModeOnDevice(WorkMode.bluetooth);
    await tester.pump();
    expect(tester.widget<WorkModeSwitch>(find.byType(WorkModeSwitch)).value, WorkMode.bluetooth);
  });

  testWidgets('D-03 低电量：顶部横幅 + 卡片图标；关掉后不再弹，恢复正常后图标消失', (tester) async {
    late MockDeviceService service;
    await tester.pumpWidget(_app(device: () => service = MockDeviceService()));
    expect(find.byType(LowBatteryBanner), findsNothing);
    expect(find.byType(LowBatteryIcon), findsNothing);

    service.setLowBatteryOnDevice(true);
    await tester.pump();
    expect(find.text('设备电量低，请及时充电'), findsOneWidget);
    expect(find.byType(LowBatteryIcon), findsOneWidget);
    // 横幅在设备卡片上方。
    expect(tester.getTopLeft(find.byType(LowBatteryBanner)).dy,
        lessThan(tester.getTopLeft(find.text('FORMS')).dy));

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    expect(find.byType(LowBatteryBanner), findsNothing);
    expect(find.byType(LowBatteryIcon), findsOneWidget);

    service.setLowBatteryOnDevice(false);
    await tester.pump();
    expect(find.byType(LowBatteryIcon), findsNothing);
    service.setLowBatteryOnDevice(true);
    await tester.pump();
    expect(find.byType(LowBatteryBanner), findsNothing, reason: '同一次连接只弹一次');
    expect(find.byType(LowBatteryIcon), findsOneWidget);
  });

  testWidgets('静音开关以 Service 回传为准（延迟 100ms）', (tester) async {
    await tester.pumpWidget(_app());

    bool muted() => tester.widget<MuteSwitch>(find.byType(MuteSwitch)).value;
    expect(muted(), isFalse);

    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();
    expect(muted(), isFalse, reason: '设备还没回传');

    await tester.pump(const Duration(milliseconds: 120));
    expect(muted(), isTrue);
    expect(find.text('MUTE'), findsOneWidget);
  });

  testWidgets('点按滚筒上的刻度：该刻度滚到正中，数字马上变，设备回传后保持', (tester) async {
    await tester.pumpWidget(_app());

    final rect = tester.getRect(find.byType(RadioDialVolume));
    // 正中是 50，往右偏 10 格的刻度是 60。
    final dx = RadioDialVolume.dxForOffset(10, rect.width);
    await tester.tapAt(Offset(rect.left + dx, rect.center.dy));
    await tester.pump();
    expect(find.text('60'), findsOneWidget, reason: '数字跟着点的刻度变，不等设备回传');

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('60'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('60'), findsOneWidget);
  });

  testWidgets('拖动滚筒的过程中，数字跟着变', (tester) async {
    await tester.pumpWidget(_app());

    final finder = find.byType(RadioDialVolume);
    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(finder).width);
    final gesture = await tester.startGesture(tester.getCenter(finder));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(-ppu, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('50'), findsNothing, reason: '还没松手，数字也要变');
    final mid = int.parse(tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('value')), matching: find.byType(Text))).data!);
    expect(mid, greaterThan(50));

    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(-ppu, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final later = int.parse(tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('value')), matching: find.byType(Text))).data!);
    expect(later, greaterThan(mid));

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('向左拖动滚筒，音量变大', (tester) async {
    await tester.pumpWidget(_app());

    final finder = find.byType(RadioDialVolume);
    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(finder).width);
    await tester.drag(finder, Offset(-ppu * 20, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('70'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('音量 ≤80 指针和数字为绿色，超过 80 变红', (tester) async {
    await tester.pumpWidget(_app());

    final finder = find.byType(RadioDialVolume);
    Color pointer() => (tester
            .widget<CustomPaint>(
              find.descendant(of: finder, matching: find.byType(CustomPaint)),
            )
            .painter as dynamic)
        .pointerColor as Color;

    expect(pointer(), AppColors.volumeNormal);
    expect(
      DefaultTextStyle.of(tester.element(find.text('50'))).style.color,
      AppColors.volumeNormal,
    );

    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(finder).width);
    await tester.drag(finder, Offset(-ppu * 45, 0)); // 50 → 95
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('95'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(pointer(), AppColors.volumeWarning);
    expect(
      DefaultTextStyle.of(tester.element(find.text('95'))).style.color,
      AppColors.volumeWarning,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('C-02 旋钮三档：L 在最左、M 在正中、H 在最右；LO 开关在旋钮下方', (tester) async {
    await tester.pumpWidget(_app());
    final knob = find.byType(GainKnob);
    Offset at(String label) =>
        tester.getCenter(find.descendant(of: knob, matching: find.text(label)));
    expect(tester.widget<GainKnob>(knob).labels, ['L', 'M', 'H']);
    final l = at('L'), m = at('M'), h = at('H');
    final c = tester.getCenter(knob);
    expect(l.dx, lessThan(c.dx));
    expect(h.dx, greaterThan(c.dx));
    expect((m.dx - c.dx).abs(), lessThan(1), reason: 'M 在正中');
    expect(m.dy, lessThan(l.dy));
    expect((l.dy - h.dy).abs(), lessThan(1), reason: 'L、H 左右对称');
    expect(find.descendant(of: knob, matching: find.text('LO')), findsNothing);

    final lo = find.byType(LoModeSwitch);
    // LO 按钮挪进旋钮底下那段空白，紧贴底座，但不压到底座上。
    final knobSize = tester.widget<GainKnob>(knob).size;
    final knobBottom = tester.getBottomLeft(knob).dy;
    expect(tester.getTopLeft(lo).dy, greaterThan(knobBottom - GainKnob.emptyBottom(knobSize) - 1));
    expect(tester.getTopLeft(lo).dy, lessThan(knobBottom), reason: '靠近旋钮');
    expect(tester.getTopLeft(lo).dy, lessThan(tester.getTopLeft(find.byType(MuteSwitch)).dy));
    // 圆形按钮：宽高相等，默认是关（暗）。
    final loSize = tester.getSize(lo);
    expect(loSize.width, loSize.height);
    expect(tester.widget<LoModeSwitch>(lo).value, isFalse);
  });

  testWidgets('C-02 切到 LO：旋钮置灰转不动（和离线时一样）；关掉 LO 恢复', (tester) async {
    await tester.pumpWidget(_app());
    GainKnob knob() => tester.widget<GainKnob>(find.byType(GainKnob));
    expect(knob().enabled, isTrue);

    await tester.tap(loButton);
    await tester.pump();
    expect(knob().enabled, isTrue, reason: '设备还没回传');
    await tester.pump(const Duration(milliseconds: 120));
    expect(knob().enabled, isFalse);
    expect(tester.widget<LoModeSwitch>(find.byType(LoModeSwitch)).value, isTrue);

    await tester.tap(find.text('H'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(knob().selectedIndex, 1, reason: 'LO 时点旋钮没反应，还停在 M');
    expect(find.text('设备已离线'), findsNothing, reason: '不是离线，不提示离线');

    await tester.tap(loButton);
    await tester.pump(const Duration(milliseconds: 120));
    expect(knob().enabled, isTrue);
    await tester.tap(find.text('H'));
    await tester.pumpAndSettle();
    expect(knob().selectedIndex, 2);
  });

  testWidgets('旋钮指示灯和指示线按档位分色：L 绿、M 黄、H 红', (tester) async {
    await tester.pumpWidget(_app());

    dynamic knob() => tester
        .widget<CustomPaint>(
          find.descendant(of: find.byType(GainKnob), matching: find.byType(CustomPaint)),
        )
        .painter;

    const expected = {
      'L': AppColors.modeLow,
      'M': AppColors.modeMid,
      'H': AppColors.modeHigh,
    };
    expect(AppColors.modeLow, const Color(0xFF4CAF50));
    expect(AppColors.modeHigh, const Color(0xFFE53935));

    for (final MapEntry(key: label, value: color) in expected.entries) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(knob().lampColor, color, reason: '$label 档指示灯');
      expect(knob().indicatorColor, color, reason: '$label 档指示线');
    }
  });

  testWidgets('LO 模式：不显示音量数字，刻度窗指针停在原来的音量（不跳到 100）、不能拖；关掉 LO 接着用', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('50'), findsOneWidget);

    await tester.tap(loButton);
    await tester.pumpAndSettle();
    expect(find.text('100'), findsNothing, reason: 'LO 时音量不能调，不显示数字');
    expect(find.text('50'), findsNothing);
    final dial = find.byType(RadioDialVolume);
    expect(tester.widget<RadioDialVolume>(dial).value, 50, reason: '不跳到 100');
    expect(tester.widget<RadioDialVolume>(dial).enabled, isFalse);

    final rect = tester.getRect(dial);
    final ppu = RadioDialVolume.pixelsPerUnit(rect.width);
    await tester.drag(dial, Offset(ppu * 30, 0), warnIfMissed: false);
    await tester.tapAt(Offset(rect.left + rect.width * 0.3, rect.center.dy));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.widget<RadioDialVolume>(dial).value, 50);

    await tester.tap(loButton);
    await tester.pumpAndSettle();
    expect(find.text('50'), findsOneWidget);
    expect(tester.widget<RadioDialVolume>(dial).enabled, isTrue);
    await tester.drag(dial, Offset(-ppu * 20, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('70'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('切到离线设备后控件不可用，点击提示设备已离线', (tester) async {
    await tester.pumpWidget(_app());

    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书房播放器'));
    await tester.pumpAndSettle();

    expect(find.text('离线'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.volume_off_rounded), warnIfMissed: false); // 离线时点击本来就会被拦截
    await tester.pump();
    expect(find.text('设备已离线'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('进入聊天页清除红点，发送后 1 秒收到客服回复', (tester) async {
    await tester.pumpWidget(_app());

    // 预置数据有一条未读。
    final badge = find.byType(Badge);
    expect(tester.widget<Badge>(badge).isLabelVisible, isTrue);

    await tester.tap(find.byTooltip('联系客服'));
    await tester.pumpAndSettle();
    expect(find.text('联系客服'), findsWidgets);

    await tester.enterText(find.byType(TextField), '你好');
    await tester.pump(); // 让发送按钮根据输入内容变为可用
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    expect(find.descendant(of: find.byType(ListView), matching: find.text('你好')), findsOneWidget);
    expect(find.textContaining('发送中'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('已发送'), findsWidgets);

    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('收到，我们正在为您查询，请稍候。'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });

  testWidgets('EQ 默认隐藏：没有 EQ 页，也不能往上滑', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('EQ'), findsNothing);
    await tester.fling(find.byType(DeviceCard), const Offset(0, -400), 1500);
    await tester.pumpAndSettle();
    expect(find.byType(EqPanel), findsNothing);
    expect(find.byType(GainKnob), findsOneWidget);
  });

  group('EQ 页（打开 showEq 时）：主页往上滑接 EQ', () {
    final eqPage = find.byType(EqPanel);

    testWidgets('在设备卡片上往上滑翻到 EQ 页，点“返回控制”回来', (tester) async {
      await tester.pumpWidget(_app(showEq: true));
      expect(eqPage, findsNothing);
      expect(find.text('EQ'), findsOneWidget, reason: '控制页底部的翻页提示');

      await tester.fling(find.byType(DeviceCard), const Offset(0, -400), 1500);
      await tester.pumpAndSettle();
      expect(eqPage, findsOneWidget);
      expect(find.byType(GainKnob), findsNothing);
      for (final hz in ['31', '63', '125', '250', '500', '1K', '2K', '4K', '8K', '16K']) {
        expect(find.text(hz), findsOneWidget);
      }

      await tester.tap(find.text('返回控制'));
      await tester.pumpAndSettle();
      expect(eqPage, findsNothing);
      expect(find.byType(GainKnob), findsOneWidget);
    });

    testWidgets('竖着拧旋钮不会翻页', (tester) async {
      await tester.pumpWidget(_app(showEq: true));
      final knob = tester.getRect(find.byType(GainKnob));
      // 从旋钮右侧快速往上甩：是在拧旋钮，不是翻页（同样的手势在设备卡片上会翻页，见上一条）。
      await tester.flingFrom(knob.centerRight - const Offset(30, -20), const Offset(0, -400), 1500);
      await tester.pumpAndSettle();
      expect(eqPage, findsNothing);
      expect(find.byType(GainKnob), findsOneWidget);
    });

    testWidgets('往上拖 31Hz 滑块：增益变大，下发给设备；重置回到 0 dB', (tester) async {
      late MockDeviceService service;
      await tester.pumpWidget(_app(device: () => service = MockDeviceService(), showEq: true));
      await tester.tap(find.text('EQ'));
      await tester.pumpAndSettle();
      expect(find.byType(Switch), findsNothing, reason: '协议里没有 EQ 总开关');

      final band = find.bySemanticsLabel('31Hz');
      await tester.drag(band, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(service.state.eq!.bands[0], greaterThan(0));
      expect(service.state.eq!.changedBands(EqSettings.flat), [0]);
      expect(eqPage, findsOneWidget, reason: '拖滑块不会翻页');

      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(service.state.eq, EqSettings.flat);
    });

    testWidgets('不知道设备有没有 EQ：EQ 页提示不支持（不提示升级固件）', (tester) async {
      await tester.pumpWidget(_app(
        showEq: true,
        device: () => MockDeviceService(states: {
          MockDeviceService.defaultDevices.first.id:
              const DeviceState(gain: Gain.mid, volume: 50, isMuted: false),
        }),
      ));
      await tester.tap(find.text('EQ'));
      await tester.pumpAndSettle();
      expect(find.text(HomePage.eqUnsupportedMessage), findsOneWidget);
      expect(eqPage, findsNothing);
    });
  });
}

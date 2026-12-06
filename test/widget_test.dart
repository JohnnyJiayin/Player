import 'package:bt_remote/app.dart';
import 'package:bt_remote/models/output_target.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/theme/app_theme.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:bt_remote/widgets/output_target_switch.dart';
import 'package:bt_remote/widgets/radio_dial_volume.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;

Widget _app() => BtRemoteApp(
      createDeviceService: MockDeviceService.new,
      // 聊天需要登录（L-01），这里的聊天用例都从已登录开始。
      createAuthService: () => MockAuthService(initialUser: MockAuthService.demoUser),
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
    );

void main() {
  testWidgets('主页显示当前设备和控件', (tester) async {
    await tester.pumpWidget(_app());

    expect(find.text('FORMS'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.byType(MuteSwitch), findsOneWidget);
    expect(find.text('LO'), findsOneWidget);
    expect(find.byType(RadioDialVolume), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(find.text('增益'), findsNothing);
    expect(find.text('USB'), findsOneWidget);
    expect(find.text('蓝牙'), findsOneWidget);
  });

  testWidgets('输出方式开关：USB / 蓝牙 切换，以 Service 回传为准（延迟 100ms）', (tester) async {
    await tester.pumpWidget(_app());

    OutputTarget target() =>
        tester.widget<OutputTargetSwitch>(find.byType(OutputTargetSwitch)).value;
    expect(target(), OutputTarget.usb);

    await tester.tap(find.text('蓝牙'));
    await tester.pump();
    expect(target(), OutputTarget.usb, reason: '设备还没回传');
    await tester.pump(const Duration(milliseconds: 120));
    expect(target(), OutputTarget.bluetooth);

    await tester.tap(find.text('USB'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(target(), OutputTarget.usb);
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

  testWidgets('点按滚筒上的刻度：该刻度滚到正中，数字以回传为准', (tester) async {
    await tester.pumpWidget(_app());

    final rect = tester.getRect(find.byType(RadioDialVolume));
    // 正中是 50，往右偏 10 格的刻度是 60。
    final dx = RadioDialVolume.dxForOffset(10, rect.width);
    await tester.tapAt(Offset(rect.left + dx, rect.center.dy));
    await tester.pump();
    expect(find.text('50'), findsOneWidget, reason: '设备还没回传');

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('60'), findsOneWidget);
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

  testWidgets('旋钮指示灯和指示线按档位分色：L 绿、M 黄、H 红、LO 白', (tester) async {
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
      'LO': AppColors.modeLineOut,
    };
    expect(AppColors.modeLow, const Color(0xFF4CAF50));
    expect(AppColors.modeHigh, const Color(0xFFE53935));
    expect(AppColors.modeLineOut, const Color(0xFFFFFFFF));

    for (final MapEntry(key: label, value: color) in expected.entries) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(knob().lampColor, color, reason: '$label 档指示灯');
      expect(knob().indicatorColor, color, reason: '$label 档指示线');
    }
  });

  testWidgets('LO 输出：音量固定 100，刻度窗不能拖；切回增益档恢复原来的音量', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('50'), findsOneWidget);

    await tester.tap(find.text('LO'));
    await tester.pumpAndSettle();
    expect(find.text('100'), findsNWidgets(1));
    final dial = find.byType(RadioDialVolume);
    expect(tester.widget<RadioDialVolume>(dial).value, 100);
    expect(tester.widget<RadioDialVolume>(dial).enabled, isFalse);

    final rect = tester.getRect(dial);
    final ppu = RadioDialVolume.pixelsPerUnit(rect.width);
    await tester.drag(dial, Offset(ppu * 30, 0), warnIfMissed: false);
    await tester.tapAt(Offset(rect.left + rect.width * 0.3, rect.center.dy));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(tester.widget<RadioDialVolume>(dial).value, 100);

    await tester.tap(find.text('H'));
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
}

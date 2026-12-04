import 'package:bt_remote/app.dart';
import 'package:bt_remote/models/device_state.dart';
import 'package:bt_remote/models/output_mode.dart';
import 'package:bt_remote/services/device_service.dart';
import 'package:bt_remote/services/mock_auth_service.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/theme/app_theme.dart';
import 'package:bt_remote/viewmodels/device_view_model.dart';
import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:bt_remote/widgets/radio_dial_volume.dart';
import 'package:bt_remote/widgets/volume_panel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'connect_device_guide_test.dart' show FakeSystemSettings;

Widget _app([MockDeviceService Function()? devices]) => BtRemoteApp(
      createDeviceService: devices ?? MockDeviceService.new,
      // 聊天需要登录（L-01），这里的聊天用例都从已登录开始。
      createAuthService: () => MockAuthService(initialUser: MockAuthService.demoUser),
      createChatService: (_) => MockChatService(failureRate: 0),
      createSystemSettings: FakeSystemSettings.new,
    );

/// 默认的当前设备（FORMS）。
const _dev1 = 'C0:49:EF:00:00:01';

/// 当前设备从 [state] 开始的 Mock。
MockDeviceService Function() _startingWith(DeviceState state) =>
    () => MockDeviceService(states: {_dev1: state});

/// 旋钮上的档位标签（不是组名）：Stack 里档位标签排在组名前面。
Finder _knobLabel(String text) =>
    find.descendant(of: find.byType(GainKnob), matching: find.text(text)).first;

VolumeStepButton _button(WidgetTester tester, Finder icon) => tester.widget(
    find.ancestor(of: icon, matching: find.byType(VolumeStepButton)));

/// 设备回传（100ms）+ 动画。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('主页显示当前设备和控件', (tester) async {
    await tester.pumpWidget(_app());

    expect(find.text('FORMS'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.byType(MuteSwitch), findsOneWidget);
    // 旋钮四档 L / M / H / LO，分 GAIN、LO 两组；没有单独的 LO 开关。
    final knob = tester.widget<GainKnob>(find.byType(GainKnob));
    expect(knob.labels, ['L', 'M', 'H', 'LO']);
    expect(knob.angles, [-60, -30, 0, 50]);
    expect(knob.selectedIndex, 1);
    expect(find.text('GAIN'), findsOneWidget);
    expect(find.text('LO'), findsNWidgets(2), reason: '档位标签 + 组名');
    expect(find.text('LO 输出中'), findsNothing);
    expect(find.byType(RadioDialVolume), findsOneWidget);
    expect(find.text('8'), findsOneWidget, reason: '初始音量 8（0–16 级）');
    expect(find.byType(VolumeStepButton), findsNWidgets(2));
  });

  testWidgets('旋钮转到 LO 发 lineOut，不提示；再转回 H 也不提示', (tester) async {
    await tester.pumpWidget(_app());
    final service = Provider.of<DeviceService>(
        tester.element(find.byType(GainKnob)), listen: false);
    GainKnob knob() => tester.widget<GainKnob>(find.byType(GainKnob));

    await tester.tap(_knobLabel('LO'));
    await _settle(tester);
    expect(service.state.outputMode, OutputMode.lineOut);
    expect(knob().selectedIndex, 3);
    expect(knob().enabled, isTrue, reason: 'LO 时旋钮照常可转');
    expect(find.text(DeviceViewModel.highGainHint), findsNothing);

    await tester.tap(_knobLabel('H'));
    await _settle(tester);
    expect(service.state.outputMode, OutputMode.high);
    expect(find.text(DeviceViewModel.highGainHint), findsNothing);
  });

  testWidgets('从低增益切到高增益：旋钮下方提示 2 秒后消失', (tester) async {
    await tester.pumpWidget(_app());

    await tester.tap(_knobLabel('H')); // M → H
    await _settle(tester);
    expect(find.text(DeviceViewModel.highGainHint), findsOneWidget);
    expect(tester.getTopLeft(find.text(DeviceViewModel.highGainHint)).dy,
        greaterThan(tester.getBottomLeft(find.byType(GainKnob)).dy));

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(DeviceViewModel.highGainHint), findsNothing);
  });

  testWidgets('设备列表里重命名：界面优先显示本地名称，没有电量和序列号', (tester) async {
    await tester.pumpWidget(_app());

    await tester.tap(find.byTooltip('设备列表'));
    await tester.pumpAndSettle();
    expect(find.textContaining('%'), findsNothing);

    await tester.tap(find.byTooltip('重命名').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '客厅');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('客厅'), findsWidgets);
    expect(find.text('在线 · FORMS'), findsOneWidget, reason: '副标题带上蓝牙名称');

    Navigator.of(tester.element(find.byType(ListView))).pop();
    await tester.pumpAndSettle();
    expect(find.text('客厅'), findsOneWidget, reason: '主页设备卡片也显示本地名称');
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
    // 正中是 8，往右偏 4 级的刻度是 12。
    final dx = RadioDialVolume.dxForOffset(4, rect.width);
    await tester.tapAt(Offset(rect.left + dx, rect.center.dy));
    await tester.pump();
    expect(find.text('8'), findsOneWidget, reason: '设备还没回传');

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('12'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('向左拖动滚筒，音量变大', (tester) async {
    await tester.pumpWidget(_app());

    final finder = find.byType(RadioDialVolume);
    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(finder).width);
    await tester.drag(finder, Offset(-ppu * 3, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('11'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('音量数字始终是主金色，音量高也不变红', (tester) async {
    await tester.pumpWidget(_app());

    Color? color(String text) => tester.widget<Text>(find.text(text)).style?.color;
    expect(color('8'), AppColors.gold);

    final finder = find.byType(RadioDialVolume);
    final ppu = RadioDialVolume.pixelsPerUnit(tester.getRect(finder).width);
    await tester.drag(finder, Offset(-ppu * 8, 0)); // 8 → 16
    await tester.pump(const Duration(milliseconds: 150));
    expect(color('16'), AppColors.gold);
    await tester.pump(const Duration(seconds: 1));
  });

  group('音量 −/+', () {
    Finder minus() => find.byIcon(Icons.remove_rounded);
    Finder plus() => find.byIcon(Icons.add_rounded);

    testWidgets('在刻度窗右下角，直径 32', (tester) async {
      await tester.pumpWidget(_app());
      final dial = tester.getRect(find.byType(RadioDialVolume));
      final p = tester.getRect(find.ancestor(of: plus(), matching: find.byType(VolumeStepButton)));
      expect(p.size, const Size(32, 32));
      expect(p.right, moreOrLessEquals(dial.right));
      expect(p.top, greaterThan(dial.bottom));
      expect(tester.getRect(minus()).center.dx, lessThan(p.left));
    });

    testWidgets('点一下 ±1 级', (tester) async {
      await tester.pumpWidget(_app());
      await tester.tap(plus());
      await _settle(tester);
      expect(find.text('9'), findsOneWidget);

      await tester.tap(minus());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(minus());
      await _settle(tester);
      expect(find.text('7'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('长按连续调节，松手停下', (tester) async {
      await tester.pumpWidget(_app());
      final g = await tester.startGesture(tester.getCenter(plus()));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10)); // 第一步：9
      for (var i = 0; i < 3; i++) {
        await tester.pump(VolumeStepButton.repeatInterval); // 10、11、12
      }
      await g.up();
      await _settle(tester);
      expect(find.text('12'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('12'), findsOneWidget, reason: '松手后不再变化');
    });

    testWidgets('到 16 时“+”置灰，到 0 时“−”置灰', (tester) async {
      await tester.pumpWidget(_app(_startingWith(
          const DeviceState(outputMode: OutputMode.mid, volume: 16, isMuted: false))));
      expect(_button(tester, plus()).canStep, isFalse);
      expect(_button(tester, minus()).canStep, isTrue);
      expect(tester.widget<Icon>(plus()).color, AppColors.disabled);
      expect(tester.widget<Icon>(minus()).color, AppColors.gold);
      await tester.tap(plus());
      await _settle(tester);
      expect(find.text('16'), findsOneWidget);

      await tester.pumpWidget(const SizedBox()); // 换一个新的 Service
      await tester.pumpWidget(_app(_startingWith(
          const DeviceState(outputMode: OutputMode.mid, volume: 1, isMuted: false))));
      await tester.tap(minus());
      await _settle(tester);
      expect(find.text('0'), findsOneWidget);
      expect(_button(tester, minus()).canStep, isFalse);
      expect(_button(tester, plus()).canStep, isTrue);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('静音时不可用', (tester) async {
      await tester.pumpWidget(_app(_startingWith(
          const DeviceState(outputMode: OutputMode.mid, volume: 8, isMuted: true))));
      expect(_button(tester, plus()).canStep, isFalse);
      expect(_button(tester, minus()).canStep, isFalse);
      await tester.tap(plus());
      await _settle(tester);
      expect(find.text('MUTE'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.volume_up_rounded)); // 取消静音
      await _settle(tester);
      expect(_button(tester, plus()).canStep, isTrue);
      expect(find.text('8'), findsOneWidget, reason: '静音期间音量没被改动');
    });

    testWidgets('离线时不可用，点击提示设备已离线', (tester) async {
      await tester.pumpWidget(_app());
      await tester.tap(find.byTooltip('设备列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书房播放器'));
      await tester.pumpAndSettle();

      expect(_button(tester, plus()).canStep, isFalse);
      expect(_button(tester, minus()).canStep, isFalse);
      await tester.tap(plus(), warnIfMissed: false);
      await tester.pump();
      expect(find.text('设备已离线'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 3));
    });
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

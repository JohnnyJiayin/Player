import 'package:bt_remote/app.dart';
import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:bt_remote/services/mock_device_service.dart';
import 'package:bt_remote/widgets/mute_switch.dart';
import 'package:bt_remote/widgets/radio_dial_volume.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app() => BtRemoteApp(
      createDeviceService: MockDeviceService.new,
      createChatService: () => MockChatService(failureRate: 0),
    );

void main() {
  testWidgets('主页显示当前设备和控件', (tester) async {
    await tester.pumpWidget(_app());

    expect(find.text('客厅播放器'), findsOneWidget);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.byType(MuteSwitch), findsOneWidget);
    expect(find.text('LO'), findsOneWidget);
    expect(find.byType(RadioDialVolume), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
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

  testWidgets('点按刻度窗跳到对应音量，数字以回传为准', (tester) async {
    await tester.pumpWidget(_app());

    final rect = tester.getRect(find.byType(RadioDialVolume));
    const inset = RadioDialVolume.horizontalInset;
    final x = rect.left + inset + (rect.width - inset * 2) * 0.8;
    await tester.tapAt(Offset(x, rect.center.dy));
    await tester.pump();
    expect(find.text('42'), findsOneWidget, reason: '设备还没回传');

    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('80'), findsOneWidget);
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

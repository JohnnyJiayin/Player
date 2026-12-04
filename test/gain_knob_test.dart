import 'dart:math' as math;

import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 和主页一致：L、M、H 等间距，H 和 LO 之间多留一段空隙。
const angles = <double>[-60, -30, 0, 50];
const labels = ['L', 'M', 'H', 'LO'];
const groups = [
  GainKnobGroup('GAIN', first: 0, last: 2),
  GainKnobGroup('LO', first: 3, last: 3),
];

void main() {
  group('四档角度', () {
    test('吸附到最近的档位：H 和 LO 的分界在 25°，超出范围取两端', () {
      expect(GainKnob.nearestIndex(-170, angles), 0);
      expect(GainKnob.nearestIndex(-46, angles), 0);
      expect(GainKnob.nearestIndex(-44, angles), 1);
      expect(GainKnob.nearestIndex(-14, angles), 2);
      expect(GainKnob.nearestIndex(24, angles), 2);
      expect(GainKnob.nearestIndex(26, angles), 3);
      expect(GainKnob.nearestIndex(170, angles), 3);
    });

    test('分隔线在 H 和 LO 正中间；组名在各组正中间', () {
      expect(GainKnob.separatorAngles(angles, groups), [25]);
      expect(GainKnob.groupAngle(angles, groups[0]), -30);
      expect(GainKnob.groupAngle(angles, groups[1]), 50);
    });
  });

  group('GainKnob 组件', () {
    const size = 300.0;
    late List<int> changes;

    /// 和主页一样：选中哪一档，就把 selectedIndex 更新成哪一档。
    Future<void> pumpKnob(WidgetTester tester, {int selected = 0}) {
      changes = [];
      return tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => GainKnob(
                size: size,
                labels: labels,
                angles: angles,
                groups: groups,
                selectedIndex: selected,
                onChanged: (i) {
                  changes.add(i);
                  setState(() => selected = i);
                },
              ),
            ),
          ),
        ),
      ));
    }

    /// 旋钮上相对圆心 [deg] 度（0° 朝上、顺时针为正）、半径 [r] 的点（落在旋钮本体上）。
    Offset at(WidgetTester tester, double deg, {double r = 50}) {
      final c = tester.getCenter(find.byType(GainKnob));
      final rad = deg * math.pi / 180;
      return c + Offset(math.sin(rad), -math.cos(rad)) * r;
    }

    /// 从 [from] 度转到 [to] 度，每次 5°。
    Future<void> rotate(WidgetTester tester, double from, double to) async {
      final g = await tester.startGesture(at(tester, from));
      final step = to > from ? 5.0 : -5.0;
      for (var a = from + step; (to - a) * step >= 0; a += step) {
        await g.moveTo(at(tester, a));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
    }

    testWidgets('显示四个档位，GAIN 和 LO 两个组名', (tester) async {
      await pumpKnob(tester);
      for (final l in ['L', 'M', 'H']) {
        expect(find.text(l), findsOneWidget);
      }
      expect(find.text('GAIN'), findsOneWidget);
      expect(find.text('LO'), findsNWidgets(2), reason: '档位标签 + 组名');
      // 组名在档位标签上方（弧外侧）。
      final label = tester.getCenter(find.text('LO').first);
      final caption = tester.getCenter(find.text('LO').last);
      expect(caption.dy, lessThan(label.dy));
      final style = tester.widget<Text>(find.text('GAIN')).style!;
      expect(style.fontSize, 11);
      expect(style.letterSpacing, 2);
    });

    testWidgets('从 L 拖过 25° 松手吸附到 LO', (tester) async {
      await pumpKnob(tester);
      await rotate(tester, -60, 35); // 旋钮转到 35°，离 LO（50°）最近
      expect(changes, [3]);
    });

    testWidgets('从 L 拖到 20° 松手吸附到 H，不会跳到 LO', (tester) async {
      await pumpKnob(tester);
      await rotate(tester, -60, 20);
      expect(changes, [2]);
    });

    testWidgets('从 LO 往回拖吸附到 M；拖过头停在 L', (tester) async {
      await pumpKnob(tester, selected: 3);
      await rotate(tester, 50, -25);
      expect(changes, [1]);

      await pumpKnob(tester, selected: 3);
      await rotate(tester, 50, -120);
      expect(changes, [0]);
    });

    testWidgets('点击档位标签直接转过去；组名不响应点击', (tester) async {
      await pumpKnob(tester);
      await tester.tap(find.text('LO').first); // 档位标签
      await tester.pumpAndSettle();
      expect(changes, [3]);

      await tester.tap(find.text('GAIN'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(changes, [3]);
    });
  });
}

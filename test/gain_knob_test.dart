import 'dart:ui';

import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('4 个档位均匀分布在-105°..105°（下方留白）', () {
    expect(
      [for (var i = 0; i < 4; i++) GainKnob.angleForIndex(i, 4)],
      [-105, -35, 35, 105],
    );
  });

  test('3 个档位（L / M / H）：L 在最左 -105°，M 在正中 0°，H 在最右 105°', () {
    expect(
      [for (var i = 0; i < 3; i++) GainKnob.angleForIndex(i, 3)],
      [-105, 0, 105],
    );
  });

  test('吸附到最近的档位', () {
    expect(GainKnob.nearestIndex(-170, 4), 0);
    expect(GainKnob.nearestIndex(-71, 4), 0);
    expect(GainKnob.nearestIndex(-69, 4), 1);
    expect(GainKnob.nearestIndex(10, 4), 2);
    expect(GainKnob.nearestIndex(75, 4), 3);
    expect(GainKnob.nearestIndex(170, 4), 3);
  });

  test('指示线颜色：正对某一档是那一档的颜色，两档之间渐变，超出范围取两端', () {
    const colors = [
      Color(0xFF00FF00),
      Color(0xFFFFFF00),
      Color(0xFFFF0000),
      Color(0xFFFFFFFF),
    ];
    for (var i = 0; i < 4; i++) {
      expect(GainKnob.colorAtAngle(GainKnob.angleForIndex(i, 4), colors), colors[i]);
    }
    expect(GainKnob.colorAtAngle(-70, colors), Color.lerp(colors[0], colors[1], 0.5));
    expect(GainKnob.colorAtAngle(70, colors), Color.lerp(colors[2], colors[3], 0.5));
    expect(GainKnob.colorAtAngle(-180, colors), colors.first);
    expect(GainKnob.colorAtAngle(180, colors), colors.last);
  });
}

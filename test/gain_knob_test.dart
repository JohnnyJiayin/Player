import 'package:bt_remote/widgets/gain_knob.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('4 个档位均匀分布在 -135°..135°', () {
    expect(
      [for (var i = 0; i < 4; i++) GainKnob.angleForIndex(i, 4)],
      [-135, -45, 45, 135],
    );
  });

  test('吸附到最近的档位', () {
    expect(GainKnob.nearestIndex(-170, 4), 0);
    expect(GainKnob.nearestIndex(-91, 4), 0);
    expect(GainKnob.nearestIndex(-89, 4), 1);
    expect(GainKnob.nearestIndex(10, 4), 2);
    expect(GainKnob.nearestIndex(100, 4), 3);
  });
}

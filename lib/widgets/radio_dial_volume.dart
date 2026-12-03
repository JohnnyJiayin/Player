import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// "收音机刻度窗"样式的音量选择器，0–100。
///
/// 在窗口任意位置按下即跳到该位置，左右拖动时指针跟随手指；
/// 回调的值已取整。[value] 决定指针位置。
class RadioDialVolume extends StatelessWidget {
  const RadioDialVolume({
    super.key,
    required this.value,
    this.enabled = true,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.height = 74,
    this.min = 0,
    this.max = 100,
  });

  final int value;
  final bool enabled;
  final ValueChanged<int>? onChangeStart;
  final ValueChanged<int>? onChanged;
  final ValueChanged<int>? onChangeEnd;
  final double height;
  final int min;
  final int max;

  /// 刻度区域左右内边距。
  static const double horizontalInset = 16;

  int _valueAt(double dx, double width) {
    final usable = width - horizontalInset * 2;
    if (usable <= 0) return min;
    final t = ((dx - horizontalInset) / usable).clamp(0.0, 1.0);
    return (min + t * (max - min)).round();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '音量',
      value: '$value',
      enabled: enabled,
      slider: true,
      increasedValue: '${(value + 1).clamp(min, max)}',
      decreasedValue: '${(value - 1).clamp(min, max)}',
      onIncrease: enabled && value < max ? () => _step(1) : null,
      onDecrease: enabled && value > min ? () => _step(-1) : null,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: AppColors.dialWindow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.divider),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              int at(Offset p) => _valueAt(p.dx, width);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 按下立即响应（onDown），不等拖动阈值。
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragDown: enabled
                    ? (d) {
                        final v = at(d.localPosition);
                        onChangeStart?.call(v);
                        onChanged?.call(v);
                      }
                    : null,
                onHorizontalDragUpdate:
                    enabled ? (d) => onChanged?.call(at(d.localPosition)) : null,
                onHorizontalDragEnd: enabled
                    ? (d) => onChangeEnd?.call(at(d.localPosition))
                    : null,
                // 只按下没有拖动（点按）时，识别器会被取消：以当前值结束。
                onHorizontalDragCancel:
                    enabled ? () => onChangeEnd?.call(value) : null,
                child: CustomPaint(
                  size: Size(width, height),
                  painter: _DialPainter(
                    value: value,
                    min: min,
                    max: max,
                    textScaler: MediaQuery.textScalerOf(context),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _step(int delta) {
    final v = (value + delta).clamp(min, max);
    onChangeStart?.call(v);
    onChanged?.call(v);
    onChangeEnd?.call(v);
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({
    required this.value,
    required this.min,
    required this.max,
    required this.textScaler,
  });

  final int value;
  final int min;
  final int max;
  final TextScaler textScaler;

  static const _shortTick = 7.0;
  static const _midTick = 12.0;
  static const _longTick = 18.0;
  static const _labelSize = 11.0;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = RadioDialVolume.horizontalInset;
    final usable = size.width - inset * 2;
    if (usable <= 0) return;
    double xOf(num v) => inset + usable * (v - min) / (max - min);

    // 基线放在偏下的位置，下面留出数字的空间。
    final baselineY = size.height * 0.62;

    // 基线
    canvas.drawLine(
      Offset(inset, baselineY),
      Offset(size.width - inset, baselineY),
      Paint()
        ..color = AppColors.dialBaseline
        ..strokeWidth = 1,
    );

    final minor = Paint()
      ..color = AppColors.tickMinor
      ..strokeWidth = 1;
    final major = Paint()
      ..color = AppColors.tickMajor
      ..strokeWidth = 1.2;

    for (var v = min; v <= max; v++) {
      final double h;
      final Paint paint;
      if (v % 10 == 0) {
        h = _longTick;
        paint = major;
      } else if (v % 5 == 0) {
        h = _midTick;
        paint = minor;
      } else if (v % 2 == 0) {
        h = _shortTick;
        paint = minor;
      } else {
        continue;
      }
      final x = xOf(v);
      canvas.drawLine(Offset(x, baselineY), Offset(x, baselineY - h), paint);

      if (v % 10 == 0) _paintLabel(canvas, '$v', Offset(x, baselineY + 5));
    }

    _paintPointer(canvas, size, xOf(value.clamp(min, max)));
  }

  void _paintLabel(Canvas canvas, String text, Offset topCenter) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: _labelSize,
          fontFeatures: [FontFeature.tabularFigures()],
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler.clamp(maxScaleFactor: 1.2),
    )..layout();
    tp.paint(canvas, topCenter - Offset(tp.width / 2, 0));
  }

  /// 贯穿上下的香槟金竖线，顶部带一个小倒三角。
  void _paintPointer(Canvas canvas, Size size, double x) {
    // 柔和光晕，让指针在深色窗口里更像发光的指示针
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = AppColors.gold.withValues(alpha: 0.25)
        ..strokeWidth = 6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = AppColors.gold
        ..strokeWidth = 2,
    );

    const w = 10.0;
    const h = 7.0;
    final triangle = Path()
      ..moveTo(x - w / 2, 0)
      ..lineTo(x + w / 2, 0)
      ..lineTo(x, h)
      ..close();
    canvas.drawPath(triangle, Paint()..color = AppColors.gold);
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.value != value ||
      old.min != min ||
      old.max != max ||
      old.textScaler != textScaler;
}

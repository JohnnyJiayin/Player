import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// "滚筒刻度"样式的音量选择器，0–16 级（PRD C-03）。
///
/// 刻度印在一个竖轴的圆筒上：指针固定在正中，左右拖动时圆筒跟着手指按级转动（吸附到整级），
/// 中间的刻度宽、两边越来越密并渐暗。每级一根刻度，0、4、8、12、16 是长刻度并标数字。
/// 点按圆筒上任意位置，该刻度会滚到正中。
/// 回调的值都是整级，[onChanged] 只在级数变化时调用。[value] 决定正中对准的刻度。
class RadioDialVolume extends StatefulWidget {
  const RadioDialVolume({
    super.key,
    required this.value,
    this.enabled = true,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.height = 74,
    this.min = 0,
    this.max = 16,
  });

  final int value;
  final bool enabled;
  final ValueChanged<int>? onChangeStart;
  final ValueChanged<int>? onChanged;
  final ValueChanged<int>? onChangeEnd;
  final double height;
  final int min;
  final int max;

  /// 圆筒左右边缘到窗口边框的距离。
  static const double horizontalInset = 12;

  /// 从圆筒正中到边缘（转过 90°）能看到多少级音量。
  static const double visibleHalfRange = 9;

  /// 每隔多少级一根长刻度并标数字。
  static const int labelEvery = 4;

  static const double _radPerUnit = (math.pi / 2) / visibleHalfRange;

  static double _radius(double width) => width / 2 - horizontalInset;

  /// 圆筒正中每 1 格音量对应的像素数；拖动按这个换算。
  static double pixelsPerUnit(double width) => _radius(width) * _radPerUnit;

  /// 相对正中偏 [offset] 格的刻度，在窗口里的横坐标（从左边算）。
  static double dxForOffset(double offset, double width) =>
      width / 2 + _radius(width) * math.sin(offset * _radPerUnit);

  /// 窗口里横坐标 [dx] 处的刻度，相对正中偏了多少格。
  static double offsetAt(double dx, double width) {
    final r = _radius(width);
    if (r <= 0) return 0;
    final s = ((dx - width / 2) / r).clamp(-1.0, 1.0);
    return math.asin(s) / _radPerUnit;
  }

  @override
  State<RadioDialVolume> createState() => _RadioDialVolumeState();
}

class _RadioDialVolumeState extends State<RadioDialVolume>
    with SingleTickerProviderStateMixin {
  /// 圆筒当前转到的位置（滚动动画中是小数，停下时是整级）。
  late double _shown = widget.value.toDouble();

  /// 圆筒正在滚向（或已停在）的整级。
  late double _target = _shown;

  /// 拖动中手指对应的位置（连续值）；null 表示没在拖。圆筒按它吸附到整级。
  double? _dragValue;

  late final AnimationController _roll = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addListener(() => setState(() => _shown = _rollAnim.value));
  Animation<double> _rollAnim = const AlwaysStoppedAnimation(0);

  @override
  void didUpdateWidget(RadioDialVolume old) {
    super.didUpdateWidget(old);
    // 拖动中以手指为准；松手或外部改值时滚动到新值。
    if (_dragValue == null && widget.value != old.value) {
      _rollTo(widget.value.toDouble());
    }
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  void _rollTo(double target, {Duration duration = _settleDuration}) {
    _target = target;
    _roll.duration = duration;
    _rollAnim = Tween(begin: _shown, end: target).animate(
      CurvedAnimation(parent: _roll, curve: Curves.easeOutCubic),
    );
    _roll.forward(from: 0);
  }

  static const _settleDuration = Duration(milliseconds: 260);

  /// 拖动时从一级跳到下一级的动画，短一些，跟手。
  static const _detentDuration = Duration(milliseconds: 90);

  int _snap(double v) => v.round().clamp(widget.min, widget.max);

  void _onDragStart(DragStartDetails d) {
    // 从圆筒要停的那一级开始算，滚动动画不用打断。
    _dragValue = _target;
    widget.onChangeStart?.call(_snap(_target));
  }

  void _onDragUpdate(DragUpdateDetails d, double width) {
    final ppu = RadioDialVolume.pixelsPerUnit(width);
    final prev = _dragValue;
    if (prev == null || ppu <= 0) return;
    // 刻度跟着手指走：往左拖，右边更大的数转到正中。
    final next = (prev - d.delta.dx / ppu)
        .clamp(widget.min.toDouble(), widget.max.toDouble());
    final before = _snap(prev);
    final after = _snap(next);
    _dragValue = next;
    if (after != before) {
      // 按级吸附：每过一级圆筒跳到该级，并轻震一下，像滚轮的卡位。
      _rollTo(after.toDouble(), duration: _detentDuration);
      HapticFeedback.selectionClick();
      widget.onChanged?.call(after);
    }
  }

  void _onDragEnd() {
    final v = _dragValue;
    if (v == null) return;
    _dragValue = null;
    final snapped = _snap(v);
    widget.onChangeEnd?.call(snapped);
    if (_target != snapped) _rollTo(snapped.toDouble());
  }

  void _onTapUp(TapUpDetails d, double width) {
    final target = _snap(
      _shown + RadioDialVolume.offsetAt(d.localPosition.dx, width),
    );
    widget.onChangeStart?.call(target);
    widget.onChanged?.call(target);
    widget.onChangeEnd?.call(target);
  }

  void _step(int delta) {
    final v = (widget.value + delta).clamp(widget.min, widget.max);
    widget.onChangeStart?.call(v);
    widget.onChanged?.call(v);
    widget.onChangeEnd?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Semantics(
      label: '音量',
      value: '${w.value}',
      enabled: w.enabled,
      slider: true,
      increasedValue: '${(w.value + 1).clamp(w.min, w.max)}',
      decreasedValue: '${(w.value - 1).clamp(w.min, w.max)}',
      onIncrease: w.enabled && w.value < w.max ? () => _step(1) : null,
      onDecrease: w.enabled && w.value > w.min ? () => _step(-1) : null,
      child: Container(
        height: w.height,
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
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 拖动的位移从按下那一刻算起，不丢掉触摸阈值那一段。
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: w.enabled ? (d) => _onTapUp(d, width) : null,
                onHorizontalDragStart: w.enabled ? _onDragStart : null,
                onHorizontalDragUpdate:
                    w.enabled ? (d) => _onDragUpdate(d, width) : null,
                onHorizontalDragEnd: w.enabled ? (_) => _onDragEnd() : null,
                onHorizontalDragCancel: w.enabled ? _onDragEnd : null,
                child: CustomPaint(
                  size: Size(width, w.height),
                  painter: _DrumPainter(
                    position: _shown,
                    min: w.min,
                    max: w.max,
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
}

class _DrumPainter extends CustomPainter {
  _DrumPainter({
    required this.position,
    required this.min,
    required this.max,
    required this.textScaler,
  });

  /// 正中对准的刻度（可以是小数）。
  final double position;
  final int min;
  final int max;
  final TextScaler textScaler;

  /// 刻度、数字和指针统一用主金色。
  static const _color = AppColors.gold;

  static const _shortTick = 9.0;
  static const _longTick = 18.0;
  static const _labelSize = 11.0;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RadioDialVolume._radius(size.width);
    if (r <= 0) return;
    final cx = size.width / 2;
    final baselineY = size.height * 0.62;
    const range = RadioDialVolume.visibleHalfRange;

    // 圆筒中间一条很淡的高光带，表现曲面。
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [
            AppColors.metalHighlight.withValues(alpha: 0),
            AppColors.metalHighlight.withValues(alpha: 0.08),
            AppColors.metalHighlight.withValues(alpha: 0),
          ],
          stops: const [0.1, 0.5, 0.9],
        ).createShader(Offset.zero & size),
    );

    final first = math.max(min, (position - range).ceil());
    final last = math.min(max, (position + range).floor());

    // 基线：只画在有刻度的那一段。
    if (first <= last) {
      canvas.drawLine(
        Offset(_x(first - position, cx, r), baselineY),
        Offset(_x(last - position, cx, r), baselineY),
        Paint()
          ..color = AppColors.dialBaseline
          ..strokeWidth = 1,
      );
    }

    for (var v = first; v <= last; v++) {
      final theta = (v - position) * RadioDialVolume._radPerUnit;
      // 越靠边越"转到背面"：变暗、变细、文字被压扁。
      // 用 0.6 次方让渐暗更缓，中间一大段都保持明亮。
      final facing = math.pow(math.cos(theta), 0.6).toDouble();
      final x = cx + r * math.sin(theta);

      // 每级一根刻度；0、4、8、12、16 是长刻度并标数字。
      final major = v % RadioDialVolume.labelEvery == 0;
      final h = major ? _longTick : _shortTick;
      // 短刻度淡一些，和长刻度拉开层次。
      final alpha = major ? facing : facing * 0.55;
      canvas.drawLine(
        Offset(x, baselineY),
        Offset(x, baselineY - h * (0.75 + 0.25 * facing)),
        Paint()
          ..color = _color.withValues(alpha: alpha)
          ..strokeWidth = (major ? 1.4 : 1) * (0.6 + 0.4 * facing),
      );

      if (major) {
        _paintLabel(canvas, '$v', Offset(x, baselineY + 5), facing);
      }
    }

    _paintEdgeShade(canvas, size);
    _paintPointer(canvas, size, cx);
  }

  double _x(num offset, double cx, double r) =>
      cx + r * math.sin(offset * RadioDialVolume._radPerUnit);

  void _paintLabel(Canvas canvas, String text, Offset topCenter, double facing) {
    if (facing < 0.08) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: _color.withValues(alpha: facing),
          fontSize: _labelSize,
          fontFeatures: const [FontFeature.tabularFigures()],
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler.clamp(maxScaleFactor: 1.2),
    )..layout();
    canvas
      ..save()
      ..translate(topCenter.dx, topCenter.dy)
      // 横向按朝向压扁，像印在弯曲表面上。
      ..scale(facing, 1)
      ..translate(-tp.width / 2, 0);
    tp.paint(canvas, Offset.zero);
    canvas.restore();
  }

  /// 左右两边压暗，像圆筒转到背光面。
  void _paintEdgeShade(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [
            AppColors.dialWindow.withValues(alpha: 0.85),
            AppColors.dialWindow.withValues(alpha: 0),
            AppColors.dialWindow.withValues(alpha: 0),
            AppColors.dialWindow.withValues(alpha: 0.85),
          ],
          stops: const [0.0, 0.3, 0.7, 1.0],
        ).createShader(Offset.zero & size),
    );
    // 上下边缘一道很窄的内阴影，增加"嵌在面板里"的深度。
    final edge = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          AppColors.shadow.withValues(alpha: 0.5),
          AppColors.shadow.withValues(alpha: 0),
          AppColors.shadow.withValues(alpha: 0),
          AppColors.shadow.withValues(alpha: 0.5),
        ],
        stops: const [0.0, 0.12, 0.88, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, edge);
  }

  /// 固定在正中的指针竖线，顶部带一个小倒三角。
  void _paintPointer(Canvas canvas, Size size, double x) {
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = _color.withValues(alpha: 0.25)
        ..strokeWidth = 6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = _color
        ..strokeWidth = 2,
    );

    const w = 10.0;
    const h = 7.0;
    final triangle = Path()
      ..moveTo(x - w / 2, 0)
      ..lineTo(x + w / 2, 0)
      ..lineTo(x, h)
      ..close();
    canvas.drawPath(triangle, Paint()..color = _color);
  }

  @override
  bool shouldRepaint(_DrumPainter old) =>
      old.position != position ||
      old.min != min ||
      old.max != max ||
      old.textScaler != textScaler;
}

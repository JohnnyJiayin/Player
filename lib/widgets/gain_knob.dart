import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

/// 旋钮的配色。默认取自 [AppColors]（香槟金），复用到别处时可以整体替换。
@immutable
class GainKnobStyle {
  const GainKnobStyle({
    this.bodyHighlight = AppColors.goldLight,
    this.bodyBase = AppColors.gold,
    this.bodyShade = AppColors.goldDark,
    this.knurl = AppColors.goldDark,
    this.indicator = AppColors.knobLabelActive,
    this.brushLight = AppColors.metalHighlight,
    this.brushDark = AppColors.metalGroove,
    this.sheen = AppColors.metalHighlight,
    this.plinth = AppColors.surface,
    this.plinthEdge = AppColors.divider,
    this.gap = AppColors.background,
    this.activeLabel = AppColors.knobLabelActive,
    this.activeText = AppColors.goldLight,
    this.inactiveLabel = AppColors.knobLabelInactive,
    this.track = AppColors.divider,
    this.disabled = AppColors.disabled,
    this.shadow = AppColors.shadow,
  });

  /// 顶面径向渐变：中心偏左上 → 中间 → 边缘。
  final Color bodyHighlight;
  final Color bodyBase;
  final Color bodyShade;

  /// 侧边滚花刻纹。
  final Color knurl;

  /// 顶面指示线（禁用时改用 [track] 的颜色）。
  /// 旋钮传了 `indicatorColors` 时以那里的颜色为准。
  final Color indicator;

  /// 同心圆拉丝纹理的亮纹 / 暗纹（绘制时只用 4%–8% 透明度）。
  final Color brushLight;
  final Color brushDark;

  /// 固定光源的扫光（绘制时只用 10%–15% 透明度）。
  final Color sheen;

  /// 旋钮下方的环形底座、底座描边、旋钮与底座之间的细缝。
  final Color plinth;
  final Color plinthEdge;
  final Color gap;

  /// 当前档位的指示灯 / 当前档位的文字 / 其他档位的文字和圆点。
  /// 旋钮传了 `indicatorColors` 时，指示灯以那里的颜色为准。
  final Color activeLabel;
  final Color activeText;
  final Color inactiveLabel;

  /// 档位刻度弧。
  final Color track;

  final Color disabled;
  final Color shadow;
}

/// 带档位的金属旋钮。
///
/// * 拖动旋钮旋转，旋转量由手指相对圆心的角度变化计算；
/// * 松手后带动画吸附到最近的档位，并给出触感反馈；
/// * 点击档位标签直接转到该档位；
/// * [selectedIndex] 是外部（设备回传）确认过的档位，对应标签高亮；
/// * [indicatorColors] 给每个档位单独指定指示灯和指示线的颜色。
///
/// 角度约定：0° 指向正上方，顺时针为正。档位均匀分布在
/// [minAngle]..[maxAngle] 之间（默认 -105°..105°，偏上半圈，下方留白），
/// 指针只在这个范围内转动。
class GainKnob extends StatefulWidget {
  const GainKnob({
    super.key,
    required this.labels,
    required this.selectedIndex,
    this.indicatorColors,
    this.onChanged,
    this.enabled = true,
    this.size = 260,
    this.minAngle = -105,
    this.maxAngle = 105,
    this.style = const GainKnobStyle(),
    this.semanticLabel = '增益',
  }) : assert(
          indicatorColors == null || indicatorColors.length == labels.length,
          'indicatorColors 要和 labels 一一对应',
        );

  /// 档位标签，从左到右。至少两个。
  final List<String> labels;

  final int selectedIndex;

  /// 每个档位的指示灯（刻度弧上的圆点）和顶面指示线的颜色，和 [labels] 一一对应。
  /// 指示灯用 [selectedIndex] 那一档的颜色；指示线跟着指针走，转到两档之间时颜色渐变过渡。
  /// 不传时用 [style] 里的 `activeLabel` / `indicator`。
  final List<Color>? indicatorColors;

  /// 用户选中新档位时回调（松手吸附或点击标签）。
  final ValueChanged<int>? onChanged;

  final bool enabled;

  /// 组件整体边长（含标签）。
  final double size;

  /// 边长为 [size] 时，组件下沿什么都不画的那段高度：档位标签只在 L / M / H 处，
  /// 底座下面留出的标签带是空的（扣掉底座投影）。下面的控件可以往上挪进这段。
  static double emptyBottom(double size) {
    final labelBand = size * 0.16;
    final plinthRadius = size / 2 - labelBand;
    return labelBand - plinthRadius * (0.05 + 0.16); // 投影下移 0.05，模糊约 2σ（σ = 0.08）
  }

  final double minAngle;
  final double maxAngle;
  final GainKnobStyle style;
  final String semanticLabel;

  /// 第 [index] 个档位对应的角度（度）。
  static double angleForIndex(
    int index,
    int count, {
    double minAngle = -105,
    double maxAngle = 105,
  }) {
    if (count <= 1) return (minAngle + maxAngle) / 2;
    return minAngle + (maxAngle - minAngle) * index / (count - 1);
  }

  /// 指针转到 [angle] 时指示线的颜色：正对某一档时就是那一档的颜色，
  /// 两档之间按角度线性过渡。[colors] 每档一个。
  static Color colorAtAngle(
    double angle,
    List<Color> colors, {
    double minAngle = -105,
    double maxAngle = 105,
  }) {
    if (colors.length == 1) return colors.first;
    final t = ((angle - minAngle) / (maxAngle - minAngle)).clamp(0.0, 1.0) *
        (colors.length - 1);
    final lower = t.floor().clamp(0, colors.length - 2);
    return Color.lerp(colors[lower], colors[lower + 1], t - lower)!;
  }

  /// 离 [angle] 最近的档位。
  static int nearestIndex(
    double angle,
    int count, {
    double minAngle = -105,
    double maxAngle = 105,
  }) {
    if (count <= 1) return 0;
    final t = ((angle - minAngle) / (maxAngle - minAngle)).clamp(0.0, 1.0);
    return (t * (count - 1)).round();
  }

  @override
  State<GainKnob> createState() => _GainKnobState();
}

class _GainKnobState extends State<GainKnob>
    with SingleTickerProviderStateMixin {
  static const _snapDuration = Duration(milliseconds: 280);

  /// 离圆心太近时角度抖动严重，忽略这一圈内的移动。
  static const _deadZoneRadius = 14.0;

  late final AnimationController _controller =
      AnimationController(vsync: this, duration: _snapDuration)
        ..addListener(_onTick);

  /// 当前绘制的角度。
  late double _angle;

  /// 正在前往（或已停在）的档位角度。
  late double _targetAngle;
  double _animFrom = 0;
  double _animTo = 0;

  bool _dragging = false;

  /// 这次按下后旋钮真的转过（只是点一下不算，松手时不“咔哒”）。
  bool _moved = false;
  double? _lastPointerAngle;
  int _dragIndex = 0;

  int get _count => widget.labels.length;

  double _angleOf(int index) => GainKnob.angleForIndex(
        index,
        _count,
        minAngle: widget.minAngle,
        maxAngle: widget.maxAngle,
      );

  int _nearest(double angle) => GainKnob.nearestIndex(
        angle,
        _count,
        minAngle: widget.minAngle,
        maxAngle: widget.maxAngle,
      );

  @override
  void initState() {
    super.initState();
    assert(widget.labels.length >= 2, 'GainKnob 至少需要两个档位');
    _angle = _targetAngle = _angleOf(_clampedIndex(widget.selectedIndex));
  }

  @override
  void didUpdateWidget(GainKnob oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _dragging) _endDrag(settle: false);
    if (_dragging) return;
    final target = _angleOf(_clampedIndex(widget.selectedIndex));
    if (target != _targetAngle) _animateTo(target);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _clampedIndex(int i) => i.clamp(0, _count - 1);

  // ------------------------------------------------------------ 动画

  void _animateTo(double target) {
    _targetAngle = target;
    _animFrom = _angle;
    _animTo = target;
    _controller.forward(from: 0);
  }

  void _onTick() {
    final t = Curves.easeOutCubic.transform(_controller.value);
    setState(() => _angle = _animFrom + (_animTo - _animFrom) * t);
  }

  // ------------------------------------------------------------ 手势

  Offset get _center => Offset(widget.size / 2, widget.size / 2);

  /// 手指相对圆心的角度：0° 朝上，顺时针为正，范围 (-180, 180]。
  double? _pointerAngle(Offset local) {
    final d = local - _center;
    if (d.distance < _deadZoneRadius) return null;
    return math.atan2(d.dx, -d.dy) * 180 / math.pi;
  }

  void _onPanStart(DragStartDetails details) {
    _controller.stop();
    _dragging = true;
    _moved = false;
    _lastPointerAngle = _pointerAngle(details.localPosition);
    _dragIndex = _nearest(_angle);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final a = _pointerAngle(details.localPosition);
    if (a == null) return;
    final last = _lastPointerAngle;
    _lastPointerAngle = a;
    if (last == null) return;

    // 跨越 ±180° 时取最短方向的增量，然后累加到旋钮角度上。
    var delta = a - last;
    if (delta > 180) delta -= 360;
    if (delta < -180) delta += 360;

    if (delta != 0) _moved = true;
    setState(() {
      _angle = (_angle + delta).clamp(widget.minAngle, widget.maxAngle);
    });

    // 拖过某个档位时轻轻"咔哒"一下，像实体旋钮的定位点。
    final index = _nearest(_angle);
    if (index != _dragIndex) {
      _dragIndex = index;
      HapticFeedback.selectionClick();
    }
  }

  void _onPanEnd(DragEndDetails details) => _endDrag(settle: true);

  void _onPanCancel() => _endDrag(settle: true);

  void _endDrag({required bool settle}) {
    if (!_dragging) return;
    _dragging = false;
    _lastPointerAngle = null;
    if (settle && _moved) {
      _selectIndex(_nearest(_angle));
    } else {
      _animateTo(_angleOf(_clampedIndex(widget.selectedIndex)));
    }
  }

  void _onLabelTap(int index) {
    if (index == widget.selectedIndex && _angle == _angleOf(index)) return;
    _selectIndex(index);
  }

  /// 吸附到 [index]：动画 + 触感反馈，档位有变化时通知外部。
  void _selectIndex(int index) {
    HapticFeedback.selectionClick();
    _animateTo(_angleOf(index));
    if (index != widget.selectedIndex) widget.onChanged?.call(index);
  }

  // ------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final labelBand = size * 0.16;
    final plinthRadius = size / 2 - labelBand;
    final labelRadius = plinthRadius + labelBand * 0.62;
    final labelBox = Size(labelBand * 1.25, labelBand * 0.8);
    final enabled = widget.enabled;
    final style = widget.style;
    final selected = _clampedIndex(widget.selectedIndex);

    final colors = widget.indicatorColors;

    final canIncrease = enabled && selected < _count - 1;
    final canDecrease = enabled && selected > 0;

    return Semantics(
      label: context.tr(widget.semanticLabel),
      value: widget.labels[selected],
      // 声明了 increase/decrease 动作，就必须同时给出对应的值。
      increasedValue: canIncrease ? widget.labels[selected + 1] : null,
      decreasedValue: canDecrease ? widget.labels[selected - 1] : null,
      enabled: enabled,
      onIncrease: canIncrease ? () => _selectIndex(selected + 1) : null,
      onDecrease: canDecrease ? () => _selectIndex(selected - 1) : null,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              // 按下就接管手势：旋钮放在可以上下滑动翻页的页面里（主页 → EQ），
              // 普通的拖动手势要移动得比翻页远才能认领，竖着拧旋钮会被翻页抢走。
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  if (enabled)
                    _EagerPanGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<_EagerPanGestureRecognizer>(
                      () => _EagerPanGestureRecognizer(debugOwner: this),
                      (r) => r
                        ..onStart = _onPanStart
                        ..onUpdate = _onPanUpdate
                        ..onEnd = _onPanEnd
                        ..onCancel = _onPanCancel,
                    ),
                },
                child: CustomPaint(
                  painter: _KnobPainter(
                    angle: _angle,
                    count: _count,
                    selectedIndex: selected,
                    minAngle: widget.minAngle,
                    maxAngle: widget.maxAngle,
                    plinthRadius: plinthRadius,
                    enabled: enabled,
                    style: style,
                    lampColor: colors?[selected] ?? style.activeLabel,
                    indicatorColor: colors == null
                        ? style.indicator
                        : GainKnob.colorAtAngle(
                            _angle,
                            colors,
                            minAngle: widget.minAngle,
                            maxAngle: widget.maxAngle,
                          ),
                  ),
                ),
              ),
            ),
            for (var i = 0; i < _count; i++)
              _positionedLabel(
                index: i,
                center: _center,
                radius: labelRadius,
                box: labelBox,
                fontSize: size * 0.06,
                isSelected: i == selected,
              ),
          ],
        ),
      ),
    );
  }

  Widget _positionedLabel({
    required int index,
    required Offset center,
    required double radius,
    required Size box,
    required double fontSize,
    required bool isSelected,
  }) {
    final rad = _angleOf(index) * math.pi / 180;
    final pos = center + Offset(math.sin(rad), -math.cos(rad)) * radius;
    final style = widget.style;
    final color = !widget.enabled
        ? style.disabled
        : isSelected
            ? style.activeText
            : style.inactiveLabel;

    return Positioned(
      left: pos.dx - box.width / 2,
      top: pos.dy - box.height / 2,
      width: box.width,
      height: box.height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? () => _onLabelTap(index) : null,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 200),
            style: TextStyle(
              color: color,
              fontSize: isSelected ? fontSize * 1.12 : fontSize,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
              letterSpacing: 1.2,
            ),
            child: ExcludeSemantics(child: Text(widget.labels[index])),
          ),
        ),
      ),
    );
  }
}

/// 香槟金拉丝铝旋钮。
///
/// 由外到内：档位刻度弧与指示灯 → 底座投影 → 深灰环形底座 → 细缝 →
/// 旋钮投影 → 侧边滚花（随旋钮转动）→ 顶面渐变 → 同心圆拉丝 →
/// 固定扫光（不随旋钮转动）→ 指示线（随旋钮转动）。
class _KnobPainter extends CustomPainter {
  _KnobPainter({
    required this.angle,
    required this.count,
    required this.selectedIndex,
    required this.minAngle,
    required this.maxAngle,
    required this.plinthRadius,
    required this.enabled,
    required this.style,
    required this.lampColor,
    required this.indicatorColor,
  });

  final double angle;
  final int count;
  final int selectedIndex;
  final double minAngle;
  final double maxAngle;
  final double plinthRadius;
  final bool enabled;
  final GainKnobStyle style;

  /// 当前档位指示灯的颜色。
  final Color lampColor;

  /// 顶面指示线的颜色。
  final Color indicatorColor;

  /// 把"0° 朝上、顺时针为正"的角度换成 Canvas 的弧度（0 在 3 点钟方向）。
  static double _canvasRad(double deg) => (deg - 90) * math.pi / 180;

  static Offset _polar(Offset c, double deg, double r) {
    final rad = deg * math.pi / 180;
    return c + Offset(math.sin(rad), -math.cos(rad)) * r;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final plinthR = plinthRadius;
    final knobR = plinthR * 0.84; // 旋钮外径（含滚花侧边）
    final gapR = knobR * 1.035; // 旋钮与底座之间的细缝
    final faceR = knobR * 0.90; // 顶面半径，外面一圈是滚花

    // 禁用时整体退成冷灰金属，结构不变。
    final highlight = enabled
        ? style.bodyHighlight
        : Color.lerp(style.disabled, style.inactiveLabel, 0.5)!;
    final base = enabled ? style.bodyBase : style.disabled;
    final shade = enabled
        ? style.bodyShade
        : Color.lerp(style.disabled, style.shadow, 0.45)!;
    final knurlColor = enabled
        ? style.knurl
        : Color.lerp(style.disabled, style.shadow, 0.55)!;

    _paintTrack(canvas, c, plinthR * 1.09);
    _paintPlinth(canvas, c, plinthR, gapR);
    _paintKnobShadow(canvas, c, knobR);
    _paintSide(canvas, c, knobR, faceR, highlight, base, shade, knurlColor);
    _paintFace(canvas, c, faceR, highlight, base, shade);
    _paintBrushing(canvas, c, faceR);
    _paintSheen(canvas, c, faceR);
    _paintIndicator(canvas, c, faceR);
  }

  /// 档位刻度弧 + 每个档位的小圆点；当前档位的点是发光的"指示灯"。
  void _paintTrack(Canvas canvas, Offset c, double r) {
    final rect = Rect.fromCircle(center: c, radius: r);
    final start = _canvasRad(minAngle);
    canvas.drawArc(
      rect,
      start,
      _canvasRad(maxAngle) - start,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = style.track,
    );

    for (var i = 0; i < count; i++) {
      final p = _polar(
        c,
        GainKnob.angleForIndex(i, count, minAngle: minAngle, maxAngle: maxAngle),
        r,
      );
      final isSelected = i == selectedIndex;
      if (isSelected && enabled) {
        canvas.drawCircle(
          p,
          8,
          Paint()
            ..color = lampColor.withValues(alpha: 0.55)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }
      canvas.drawCircle(
        p,
        isSelected ? 3.4 : 2,
        Paint()
          ..color = !enabled
              ? style.disabled
              : isSelected
                  ? lampColor
                  : style.inactiveLabel,
      );
    }
  }

  /// 深灰环形底座，中间挖出细缝，像旋钮嵌在面板里。
  void _paintPlinth(Canvas canvas, Offset c, double plinthR, double gapR) {
    // 底座自身的投影
    canvas.drawCircle(
      c + Offset(0, plinthR * 0.05),
      plinthR,
      Paint()
        ..color = style.shadow.withValues(alpha: 0.7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, plinthR * 0.08),
    );

    final rect = Rect.fromCircle(center: c, radius: plinthR);
    canvas.drawCircle(
      c,
      plinthR,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(style.plinth, style.brushLight, 0.05)!,
            style.plinth,
            Color.lerp(style.plinth, style.shadow, 0.35)!,
          ],
        ).createShader(rect),
    );
    // 底座外沿的细描边，上沿略亮，像倒角
    canvas.drawCircle(
      c,
      plinthR - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            style.brushLight.withValues(alpha: 0.10),
            style.plinthEdge.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    // 细缝：比旋钮略大一圈的纯黑凹槽
    canvas.drawCircle(c, gapR, Paint()..color = style.gap);
    canvas.drawCircle(
      c,
      gapR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = style.plinthEdge,
    );
  }

  /// 旋钮落在底座上的柔和投影，让它看起来是凸起的实体。
  void _paintKnobShadow(Canvas canvas, Offset c, double knobR) {
    canvas.drawCircle(
      c + Offset(0, knobR * 0.07),
      knobR * 0.99,
      Paint()
        ..color = style.shadow.withValues(alpha: 0.85)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, knobR * 0.07),
    );
  }

  /// 侧边：比顶面深一档的金属环 + 细密滚花（随旋钮转动）。
  void _paintSide(
    Canvas canvas,
    Offset c,
    double knobR,
    double faceR,
    Color highlight,
    Color base,
    Color shade,
    Color knurlColor,
  ) {
    final rect = Rect.fromCircle(center: c, radius: knobR);
    canvas.drawCircle(
      c,
      knobR,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, shade, Color.lerp(shade, style.shadow, 0.35)!],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(rect),
    );

    final knurl = Paint()
      ..color = knurlColor
      ..strokeWidth = math.max(0.8, knobR * 0.012)
      ..strokeCap = StrokeCap.butt;
    final knurlLight = Paint()
      ..color = highlight.withValues(alpha: 0.35)
      ..strokeWidth = 0.6;
    const teeth = 120;
    for (var i = 0; i < teeth; i++) {
      final deg = angle + i * 360 / teeth;
      canvas.drawLine(
        _polar(c, deg, faceR + 0.5),
        _polar(c, deg, knobR - 0.5),
        knurl,
      );
      // 每道刻纹旁一条极细的亮边，让刻纹有凹凸感
      final d2 = deg + 360 / teeth * 0.45;
      canvas.drawLine(
        _polar(c, d2, faceR + 0.5),
        _polar(c, d2, knobR - 0.5),
        knurlLight,
      );
    }

    // 外沿暗线，收住轮廓
    canvas.drawCircle(
      c,
      knobR - 0.4,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = style.shadow.withValues(alpha: 0.45),
    );
  }

  /// 顶面：香槟金径向渐变，中心偏左上。
  void _paintFace(
    Canvas canvas,
    Offset c,
    double faceR,
    Color highlight,
    Color base,
    Color shade,
  ) {
    final rect = Rect.fromCircle(center: c, radius: faceR);
    canvas.drawCircle(
      c,
      faceR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.4),
          radius: 1.25,
          colors: [highlight, base, shade],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(rect),
    );
    // 顶面与滚花之间的倒角：上沿亮、下沿暗
    canvas.drawCircle(
      c,
      faceR - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            style.brushLight.withValues(alpha: 0.35),
            style.shadow.withValues(alpha: 0.35),
          ],
        ).createShader(rect),
    );
  }

  /// 同心圆拉丝：极细的圆交替用极淡的白色和深棕色（4%–8% 透明度），
  /// 透明度按半径做伪随机起伏，避免纹路过于规整。
  void _paintBrushing(Canvas canvas, Offset c, double faceR) {
    final light = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    final dark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;

    const spacing = 1.1;
    var i = 0;
    for (var r = 2.0; r < faceR - 1.5; r += spacing, i++) {
      final noise = (math.sin(i * 12.9898) * 43758.5453) % 1.0; // 0..1 伪随机
      final alpha = 0.04 + 0.04 * noise.abs(); // 4%–8%
      if (i.isEven) {
        light.color = style.brushLight.withValues(alpha: alpha);
        canvas.drawCircle(c, r, light);
      } else {
        dark.color = style.brushDark.withValues(alpha: alpha);
        canvas.drawCircle(c, r, dark);
      }
    }
  }

  /// 固定光源扫光：左上方一道柔和的锥形高光，右下方一道更弱的反光。
  /// 不随旋钮转动。
  void _paintSheen(Canvas canvas, Offset c, double faceR) {
    final rect = Rect.fromCircle(center: c, radius: faceR);
    final sheen = style.sheen;
    final peak = enabled ? 0.14 : 0.08;

    // 车削金属的锥形反光：SweepGradient 的 0 在 3 点钟方向、顺时针，
    // 左上方 ≈ 225°（0.625），右下方 ≈ 45°（0.125）。
    canvas.drawCircle(
      c,
      faceR,
      Paint()
        ..shader = SweepGradient(
          colors: [
            sheen.withValues(alpha: 0.0),
            sheen.withValues(alpha: peak * 0.4),
            sheen.withValues(alpha: 0.0),
            sheen.withValues(alpha: 0.0),
            sheen.withValues(alpha: peak),
            sheen.withValues(alpha: 0.0),
            sheen.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.125, 0.25, 0.50, 0.625, 0.75, 1.0],
        ).createShader(rect),
    );

    // 左上方一团柔光
    canvas.drawCircle(
      c,
      faceR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.45, -0.55),
          radius: 0.65,
          colors: [
            sheen.withValues(alpha: peak * 0.8),
            sheen.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );
  }

  /// 顶面靠近边缘的一条短细刻线：亮边在下（槽口受光），深色在上。
  void _paintIndicator(Canvas canvas, Offset c, double faceR) {
    final from = faceR * 0.62;
    final to = faceR * 0.86;
    final width = math.max(2.0, faceR * 0.045);
    const lip = Offset(0.7, 0.9);

    canvas.drawLine(
      _polar(c, angle, from) + lip,
      _polar(c, angle, to) + lip,
      Paint()
        ..color = style.brushLight.withValues(alpha: enabled ? 0.30 : 0.15)
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      _polar(c, angle, from),
      _polar(c, angle, to),
      Paint()
        ..color = enabled ? indicatorColor : style.track
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_KnobPainter old) =>
      old.angle != angle ||
      old.count != count ||
      old.selectedIndex != selectedIndex ||
      old.minAngle != minAngle ||
      old.maxAngle != maxAngle ||
      old.plinthRadius != plinthRadius ||
      old.enabled != enabled ||
      old.style != style ||
      old.lampColor != lampColor ||
      old.indicatorColor != indicatorColor;
}

/// 手指按下就赢得手势竞争的拖动识别器，外层的滚动 / 翻页拿不到这次触摸。
class _EagerPanGestureRecognizer extends PanGestureRecognizer {
  _EagerPanGestureRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

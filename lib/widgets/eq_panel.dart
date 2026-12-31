import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../models/eq_settings.dart';
import '../theme/app_theme.dart';

/// 10 段图示均衡器：顶部标题和重置，下面是 10 个频点（竖向滑块）。
///
/// 协议里没有 EQ 总开关和前级增益（5.9），所以这里也没有。
/// 拖动期间依次回调 [onChangeStart] → [onBandChanged] → [onChangeEnd]。双击某个频点把它归零。
class EqPanel extends StatelessWidget {
  const EqPanel({
    super.key,
    required this.eq,
    required this.enabled,
    required this.onReset,
    required this.onChangeStart,
    required this.onBandChanged,
    required this.onChangeEnd,
  });

  final EqSettings eq;
  final bool enabled;
  final VoidCallback onReset;
  final VoidCallback onChangeStart;
  final void Function(int band, double db) onBandChanged;
  final VoidCallback onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(canReset: enabled && !eq.isFlat, onReset: onReset),
        const SizedBox(height: 16),
        Expanded(
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: enabled ? 1 : AppColors.mutedDialOpacity,
            child: EqBands(
              bands: eq.bands,
              enabled: enabled,
              onChangeStart: onChangeStart,
              onChanged: onBandChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.canReset, required this.onReset});

  final bool canReset;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.cardBorder, width: 0.8),
      ),
      child: Row(
        children: [
          const Text(
            'EQ',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              letterSpacing: 1,
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: canReset ? onReset : null,
            child: Text(context.tr('重置')),
          ),
        ],
      ),
    );
  }
}

/// 10 个竖向频段滑块，背景是 +6 / 0 / -6 dB 的刻度点，底下是频率。
class EqBands extends StatefulWidget {
  const EqBands({
    super.key,
    required this.bands,
    required this.enabled,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final List<double> bands;
  final bool enabled;
  final VoidCallback onChangeStart;
  final void Function(int band, double db) onChanged;
  final VoidCallback onChangeEnd;

  /// 右侧 dB 刻度文字那一栏的宽度。
  static const scaleWidth = 34.0;

  /// 滑块圆点的半径。轨道上下各留出这么多，圆点到顶 / 到底时不会被裁掉。
  static const thumbRadius = 10.0;

  /// 画刻度点的 dB 值。
  static const gridDb = [6.0, 0.0, -6.0];

  @override
  State<EqBands> createState() => _EqBandsState();
}

class _EqBandsState extends State<EqBands> {
  /// 正在拖的频段，拖的时候上方显示它的数值。
  int? _active;

  static const _valueRowHeight = 20.0;
  static const _labelRowHeight = 28.0;

  @override
  Widget build(BuildContext context) {
    final bands = widget.bands;
    return Column(
      children: [
        SizedBox(
          height: _valueRowHeight,
          child: Row(
            children: [
              for (var i = 0; i < bands.length; i++)
                Expanded(
                  child: Center(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 120),
                      opacity: _active == i ? 1 : 0,
                      child: Text(
                        _shortDb(bands[i]),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: const TextStyle(
                          color: AppColors.goldLight,
                          fontSize: 11,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: EqBands.scaleWidth),
            ],
          ),
        ),
        Expanded(
          child: CustomPaint(
            painter: _GridPainter(columns: bands.length),
            child: Row(
              children: [
                for (var i = 0; i < bands.length; i++)
                  Expanded(
                    child: _BandSlider(
                      value: bands[i],
                      enabled: widget.enabled,
                      semanticLabel: '${EqSettings.frequencyLabel(EqSettings.frequencies[i])}Hz',
                      onChangeStart: () {
                        setState(() => _active = i);
                        widget.onChangeStart();
                      },
                      onChanged: (db) => widget.onChanged(i, db),
                      onChangeEnd: () {
                        setState(() => _active = null);
                        widget.onChangeEnd();
                      },
                    ),
                  ),
                const SizedBox(width: EqBands.scaleWidth),
              ],
            ),
          ),
        ),
        SizedBox(
          height: _labelRowHeight,
          child: Row(
            children: [
              for (final hz in EqSettings.frequencies)
                Expanded(
                  child: Center(
                    child: Text(
                      EqSettings.frequencyLabel(hz),
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                    ),
                  ),
                ),
              const SizedBox(width: EqBands.scaleWidth),
            ],
          ),
        ),
      ],
    );
  }

  static String _shortDb(double db) => EqSettings.formatDb(db).replaceAll(' dB', '');
}

/// dB 值在轨道上的纵坐标（轨道区域高度为 [height]）。
double _yOf(double db, double height) {
  const r = EqBands.thumbRadius;
  final t = (EqSettings.maxDb - db) / (EqSettings.maxDb - EqSettings.minDb);
  return r + t * (height - 2 * r);
}

/// 一个竖向频段滑块：上下拖动按相对位移改值（步进 1 dB），双击归零。
class _BandSlider extends StatefulWidget {
  const _BandSlider({
    required this.value,
    required this.enabled,
    required this.semanticLabel,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double value;
  final bool enabled;
  final String semanticLabel;
  final VoidCallback onChangeStart;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeEnd;

  @override
  State<_BandSlider> createState() => _BandSliderState();
}

class _BandSliderState extends State<_BandSlider> {
  double _startValue = 0;
  double _dragDy = 0;
  bool _dragging = false;

  void _start(DragStartDetails _) {
    _startValue = widget.value;
    _dragDy = 0;
    _dragging = true;
    widget.onChangeStart();
  }

  void _update(DragUpdateDetails d, double height) {
    if (!_dragging) return;
    _dragDy += d.delta.dy;
    final span = height - 2 * EqBands.thumbRadius;
    if (span <= 0) return;
    final db = _startValue - _dragDy / span * (EqSettings.maxDb - EqSettings.minDb);
    widget.onChanged(EqSettings.snap(db));
  }

  void _end() {
    if (!_dragging) return;
    _dragging = false;
    widget.onChangeEnd();
  }

  void _set(double db) {
    widget.onChangeStart();
    widget.onChanged(EqSettings.snap(db));
    widget.onChangeEnd();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final value = widget.value;
    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: EqSettings.formatDb(value),
      increasedValue: EqSettings.formatDb(EqSettings.snap(value + EqSettings.stepDb)),
      decreasedValue: EqSettings.formatDb(EqSettings.snap(value - EqSettings.stepDb)),
      enabled: enabled,
      onIncrease: enabled && value < EqSettings.maxDb
          ? () => _set(value + EqSettings.stepDb)
          : null,
      onDecrease: enabled && value > EqSettings.minDb
          ? () => _set(value - EqSettings.stepDb)
          : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: enabled ? _start : null,
            onVerticalDragUpdate: enabled ? (d) => _update(d, height) : null,
            onVerticalDragEnd: enabled ? (_) => _end() : null,
            onVerticalDragCancel: enabled ? _end : null,
            onDoubleTap: enabled && value != 0 ? () => _set(0) : null,
            child: CustomPaint(
              size: Size(constraints.maxWidth, height),
              painter: _BandPainter(value: value, enabled: enabled),
            ),
          );
        },
      ),
    );
  }
}

class _BandPainter extends CustomPainter {
  const _BandPainter({required this.value, required this.enabled});

  final double value;
  final bool enabled;

  static const _trackWidth = 5.0;

  @override
  void paint(Canvas canvas, Size size) {
    const r = EqBands.thumbRadius;
    final cx = size.width / 2;
    final track = RRect.fromLTRBR(
      cx - _trackWidth / 2,
      r,
      cx + _trackWidth / 2,
      size.height - r,
      const Radius.circular(_trackWidth / 2),
    );
    canvas.drawRRect(track, Paint()..color = AppColors.surface);
    canvas.drawRRect(
      track,
      Paint()
        ..color = AppColors.divider
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    // 0 dB 到圆点之间用金色标出。
    final y = _yOf(value, size.height);
    final zero = _yOf(0, size.height);
    if (value != 0) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          cx - _trackWidth / 2,
          y < zero ? y : zero,
          cx + _trackWidth / 2,
          y < zero ? zero : y,
          const Radius.circular(_trackWidth / 2),
        ),
        Paint()..color = enabled ? AppColors.gold : AppColors.disabled,
      );
    }

    final center = Offset(cx, y);
    if (enabled) {
      canvas.drawCircle(
        center,
        r + 3,
        Paint()
          ..color = AppColors.gold.withValues(alpha: 0.18)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.4),
          colors: enabled
              ? const [AppColors.goldLight, AppColors.gold]
              : const [AppColors.textSecondary, AppColors.disabled],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_BandPainter old) => old.value != value || old.enabled != enabled;
}

/// 背景刻度：相邻滑块之间在 +6 / 0 / -6 dB 处各画一个小点，右侧标出 dB 值。
class _GridPainter extends CustomPainter {
  const _GridPainter({required this.columns});

  final int columns;

  @override
  void paint(Canvas canvas, Size size) {
    final columnWidth = (size.width - EqBands.scaleWidth) / columns;
    final dot = Paint()..color = AppColors.disabled;
    for (final db in EqBands.gridDb) {
      final y = _yOf(db, size.height);
      for (var i = 1; i < columns; i++) {
        canvas.drawCircle(Offset(columnWidth * i, y), 2, dot);
      }
      final label = TextPainter(
        text: TextSpan(
          text: '${db.toStringAsFixed(0)}dB',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(
        canvas,
        Offset(
          size.width - EqBands.scaleWidth + (EqBands.scaleWidth - label.width) / 2 + 2,
          y - label.height / 2,
        ),
      );
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.columns != columns;
}

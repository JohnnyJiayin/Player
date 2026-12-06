import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 分段按钮里的一段。
@immutable
class ToggleSegment<T> {
  const ToggleSegment({
    required this.value,
    required this.label,
    this.icon,
    this.slashed = false,
    String? semanticLabel,
  }) : semanticLabel = semanticLabel ?? label;

  final T value;
  final String label;
  final IconData? icon;

  /// 文字上画一道斜杠（左上到右下），表示“关”，和静音图标的斜杠一个意思。
  final bool slashed;

  /// 读屏读的文字，默认就是 [label]。
  final String semanticLabel;
}

/// 两段（或多段）的分段按钮，当前那一段用香槟金高亮；外观和 `MuteSwitch` 一致。
/// 点当前那一段不回调。禁用（离线）时的置灰由外层统一处理。
class SegmentedToggle<T> extends StatelessWidget {
  const SegmentedToggle({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final List<ToggleSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in segments) ...[
            if (!identical(s, segments.first)) const SizedBox(width: 2),
            _Segment(
              key: ValueKey<Object?>(s.value),
              segment: s,
              selected: s.value == value,
              onTap: enabled && s.value != value ? () => onChanged(s.value) : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.segment,
    required this.selected,
    required this.onTap,
  });

  final ToggleSegment<Object?> segment;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(19));
    final color = selected ? AppColors.gold : AppColors.textSecondary;
    final icon = segment.icon;
    return Semantics(
      button: true,
      selected: selected,
      label: segment.semanticLabel,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 36,
            constraints: const BoxConstraints(minWidth: 52),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: selected ? AppColors.gold.withValues(alpha: 0.14) : Colors.transparent,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 6),
                ],
                CustomPaint(
                  foregroundPainter: segment.slashed ? _SlashPainter(color) : null,
                  child: Text(
                    segment.label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: color,
                          letterSpacing: 1,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 从左上到右下的一道斜杠，盖在文字上。
class _SlashPainter extends CustomPainter {
  const _SlashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(-2, -1), Offset(size.width + 2, size.height + 1), paint);
  }

  @override
  bool shouldRepaint(_SlashPainter old) => old.color != color;
}

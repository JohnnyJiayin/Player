import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

/// 在线：绿点 + "已连接"；离线：灰点 + "离线"；
/// 在线但不能控制（[warning] 不为空，如“需要更新 App”）：金色点 + 这段文字。
class ConnectionStatus extends StatelessWidget {
  const ConnectionStatus({
    super.key,
    required this.isOnline,
    this.onlineText = '已连接',
    this.offlineText = '离线',
    this.warning,
  });

  final bool isOnline;
  final String onlineText;
  final String offlineText;

  /// 设备在线但有问题时显示的文字。
  final String? warning;

  @override
  Widget build(BuildContext context) {
    final warn = isOnline ? warning : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusDot(isOnline: isOnline, color: warn == null ? null : AppColors.gold),
        const SizedBox(width: 6),
        Text(
          context.tr(warn ?? (isOnline ? onlineText : offlineText)),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
        ),
      ],
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.isOnline, this.size = 8, this.color});

  final bool isOnline;
  final double size;

  /// 在线时的颜色，默认绿色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final onlineColor = color ?? AppColors.online;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isOnline ? onlineColor : AppColors.textSecondary,
        boxShadow: isOnline
            ? [
                BoxShadow(
                  color: onlineColor.withValues(alpha: 0.5),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
    );
  }
}

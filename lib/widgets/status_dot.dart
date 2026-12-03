import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 在线：绿点 + "已连接"；离线：灰点 + "离线"。
class ConnectionStatus extends StatelessWidget {
  const ConnectionStatus({
    super.key,
    required this.isOnline,
    this.onlineText = '已连接',
    this.offlineText = '离线',
  });

  final bool isOnline;
  final String onlineText;
  final String offlineText;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusDot(isOnline: isOnline),
        const SizedBox(width: 6),
        Text(
          isOnline ? onlineText : offlineText,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
        ),
      ],
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.isOnline, this.size = 8});

  final bool isOnline;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isOnline ? AppColors.online : AppColors.textSecondary,
        boxShadow: isOnline
            ? [
                BoxShadow(
                  color: AppColors.online.withValues(alpha: 0.5),
                  blurRadius: 6,
                ),
              ]
            : null,
      ),
    );
  }
}

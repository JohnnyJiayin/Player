import 'package:flutter/material.dart';
import '../l10n/app_language.dart';

/// 设备离线时挡住 [child] 的所有手势，点击时用 SnackBar 提示。
/// 置灰由 [child] 自己根据 enabled 状态完成。
class OfflineGuard extends StatelessWidget {
  const OfflineGuard({
    super.key,
    required this.isOffline,
    required this.child,
    this.message = '设备已离线',
  });

  final bool isOffline;
  final Widget child;
  final String message;

  @override
  Widget build(BuildContext context) {
    if (!isOffline) return child;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _notify(context),
      child: AbsorbPointer(child: child),
    );
  }

  void _notify(BuildContext context) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(context.tr(message)),
          duration: const Duration(seconds: 2),
        ),
      );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';

/// 注销确认页（L-07）：说明后果，二次确认后删除账号、会话和消息记录。
class DeleteAccountPage extends StatelessWidget {
  const DeleteAccountPage({super.key});

  static const deletedMessage = '账号已注销';

  static const _consequences = [
    '账号会被永久删除，不能再用它登录',
    '你和客服的全部聊天记录会被永久删除',
    '以上内容删除后无法恢复',
  ];

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AuthViewModel>();
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('注销账号'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          children: [
            const Icon(Icons.warning_amber_rounded, size: 48, color: AppColors.error),
            const SizedBox(height: 16),
            Text(context.tr('注销后：'), style: textTheme.titleMedium),
            const SizedBox(height: 12),
            for (final line in _consequences)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  '),
                    Expanded(child: Text(context.tr(line), style: textTheme.bodyLarge)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              context.tr('控制播放器不需要账号，注销后可以照常使用。以后用同一个手机号或 Apple 账号再次登录，会得到一个全新的账号，之前的聊天记录不会回来。'),
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 32),
            FilledButton(
              key: const Key('deleteAccount.submit'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: AppColors.textPrimary,
              ),
              onPressed: vm.isDeleting ? null : () => _confirm(context),
              child: vm.isDeleting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(context.tr('注销账号')),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: vm.isDeleting ? null : () => Navigator.of(context).pop(),
              child: Text(context.tr('暂不注销')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('确定注销账号？')),
        content: Text(context.tr('账号和聊天记录将被永久删除，无法恢复。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('取消')),
          ),
          TextButton(
            key: const Key('deleteAccount.confirm'),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.tr('确认注销')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final result = await context.read<AuthViewModel>().deleteAccount();
    if (result.ok) {
      // 注销后回到控制主页，遥控功能不受影响。
      navigator.popUntil((route) => route.isFirst);
    }
    final message = result.ok ? deletedMessage : result.message;
    if (message == null) return;
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(messenger.context.tr(message)), duration: const Duration(seconds: 3)));
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';
import '../viewmodels/auth_view_model.dart';
import '../views/delete_account_page.dart';

enum _AccountAction { logout, delete }

/// 聊天页 / 会话列表右上角的账号菜单：退出登录（L-06）、注销账号（L-07）。
///
/// 管理员账号由后台创建，不能在 App 里注销，所以管理员看不到“注销账号”。
class AccountMenuButton extends StatelessWidget {
  const AccountMenuButton({super.key});

  static const loggedOutMessage = '已退出登录';

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthViewModel>().user;
    if (user == null) return const SizedBox.shrink();

    return PopupMenuButton<_AccountAction>(
      tooltip: context.tr('账号'),
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (action) => switch (action) {
        _AccountAction.logout => _confirmLogout(context),
        _AccountAction.delete => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DeleteAccountPage()),
          ),
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          enabled: false,
          child: Text(
            user.phoneMasked == null ? user.displayName : '${user.displayName}  ${user.phoneMasked}',
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(value: _AccountAction.logout, child: Text(context.tr('退出登录'))),
        if (!user.isAdmin)
          PopupMenuItem(
            value: _AccountAction.delete,
            child: Text(context.tr('注销账号'), style: const TextStyle(color: AppColors.error)),
          ),
      ],
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('退出登录？')),
        content: Text(context.tr('退出后仍然可以控制播放器；再次联系客服时需要重新登录。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('取消')),
          ),
          TextButton(
            key: const Key('account.confirmLogout'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.tr('退出登录')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await context.read<AuthViewModel>().logout();
    // L-06：退出后回到控制主页。
    navigator.popUntil((route) => route.isFirst);
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(messenger.context.tr(loggedOutMessage)),
        duration: const Duration(seconds: 2),
      ));
  }
}

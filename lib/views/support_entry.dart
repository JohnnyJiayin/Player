import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../viewmodels/auth_view_model.dart';
import 'admin_inbox_page.dart';
import 'chat_page.dart';
import 'login_page.dart';

/// “联系客服”入口（主页右上角、需要升级固件的提示里都用它）。
///
/// L-01：已登录直接进去；未登录先进登录页，登录成功后再进去。
void openSupport(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => supportPageFor(context)),
  );
}

/// L-08：按账号角色决定进哪个页面——普通用户进自己的会话，管理员进会话列表；
/// 没登录进登录页。
Widget supportPageFor(BuildContext context) {
  final user = context.read<AuthViewModel>().user;
  if (user == null) return const LoginPage();
  return user.isAdmin ? const AdminInboxPage() : const ChatPage();
}

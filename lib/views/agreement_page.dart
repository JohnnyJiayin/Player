import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

enum Agreement {
  terms('用户协议'),
  privacy('隐私政策');

  const Agreement(this.title);
  final String title;
}

/// 协议查看页（L-04）。
class AgreementPage extends StatelessWidget {
  const AgreementPage({super.key, required this.agreement});

  final Agreement agreement;

  // TODO(#3): 《用户协议》《隐私政策》正文由项目负责人提供，拿到后替换这里的占位文字。
  static const placeholder = '正文待补充。\n\n本页为占位内容，正式版本上线前会替换为完整的协议文本。';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(agreement.title))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Text(
          context.tr(placeholder),
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: AppColors.textSecondary, height: 1.6),
        ),
      ),
    );
  }
}

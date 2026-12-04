import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'support_entry.dart';

/// USB 升级固件的教程（PRD D-08）。
class FirmwareUpdateGuidePage extends StatelessWidget {
  const FirmwareUpdateGuidePage({super.key});

  // TODO(#70 Q12): USB 升级教程由谁提供还没定。下面是占位步骤，
  // 拿到正式教程（固件下载地址、升级工具、具体操作）后替换。
  static const steps = <String>[
    '准备一台电脑和一根 USB 数据线。',
    '向客服获取最新固件和升级工具。',
    '用 USB 数据线把播放器连到电脑，按升级工具的提示完成升级。',
    '升级完成后重启播放器，在手机系统蓝牙设置里重新连接，再回到 App。',
  ];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('USB 升级固件')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '这台播放器的固件还不支持用 App 控制，需要用 USB 升级一次固件。升级只能通过 USB 完成，App 内不能升级。',
              style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.6),
            ),
            const SizedBox(height: 20),
            for (final (i, step) in steps.indexed) _Step(number: i + 1, text: step),
            const SizedBox(height: 12),
            Text(
              '详细步骤和固件下载方式请联系客服获取。',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () => openSupport(context),
              icon: const Icon(Icons.chat_bubble_outline_rounded),
              label: const Text('联系客服'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.gold),
            ),
            child: Text(
              '$number',
              style: textTheme.labelMedium?.copyWith(color: AppColors.gold),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: textTheme.bodyLarge?.copyWith(color: AppColors.textPrimary, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

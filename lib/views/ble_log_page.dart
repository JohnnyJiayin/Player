import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../protocol/ble_log.dart';
import '../theme/app_theme.dart';

/// 联调用：在屏幕上看 BLE 收发的原始字节（[BleLog]）。最新的在最上面。
class BleLogPage extends StatelessWidget {
  const BleLogPage({super.key, required this.log, this.commands});

  final BleLog log;

  /// 有的话页面顶上显示两个调试按钮：手动发 GET_DEVICE_INFO / GET_STATE。
  final BleDebugCommands? commands;

  static const emptyMessage = '还没有收发数据\n连上设备或操作一下就会显示';
  static const copiedMessage = '已复制全部日志';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BLE 日志'),
        actions: [
          IconButton(
            tooltip: '复制全部',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: log.export()));
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(const SnackBar(content: Text(copiedMessage)));
            },
          ),
          IconButton(
            tooltip: '清空',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: log.clear,
          ),
        ],
      ),
      body: Column(
        children: [
          if (commands case final c?)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: c.debugGetDeviceInfo,
                      child: const _ButtonLabel('发 GET_DEVICE_INFO'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: c.debugGetState,
                      child: const _ButtonLabel('发 GET_STATE'),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(child: _entryList()),
        ],
      ),
    );
  }

  Widget _entryList() {
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final entries = log.entries.reversed.toList();
        if (entries.isEmpty) {
          return const Center(
            child: Text(
              emptyMessage,
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary, height: 1.6),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          itemCount: entries.length,
          separatorBuilder: (_, _) =>
              const Divider(height: 1, color: AppColors.divider),
          itemBuilder: (context, i) => _EntryTile(entries[i]),
        );
      },
    );
  }
}

/// 按钮文字一行放下，放不下就缩小，不折行。
class _ButtonLabel extends StatelessWidget {
  const _ButtonLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, softWrap: false),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile(this.entry);

  final BleLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final text = entry.text;
    final color = text.startsWith('发送')
        ? AppColors.gold
        : text.startsWith('收到')
        ? AppColors.textPrimary
        : text.contains('检验通过') || text.startsWith('握手成功')
        ? const Color(0xFF81C784)
        : const Color(0xFFE57373); // 丢掉、超时、格式不对、检验不通过
    final time = entry.toString().substring(0, 12);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SelectableText.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$time  ',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            TextSpan(
              text: text,
              style: TextStyle(color: color),
            ),
          ],
        ),
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 12.5,
          height: 1.4,
        ),
      ),
    );
  }
}

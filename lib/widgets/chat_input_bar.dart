import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../theme/app_theme.dart';

/// 聊天页底部：“+”（发图片 / 文件）、输入框、金色发送按钮。
class ChatInputBar extends StatefulWidget {
  const ChatInputBar({super.key, required this.onSend, this.onAttach});

  final ValueChanged<String> onSend;

  /// 点“+”：选图片或文件。不传就不显示“+”。
  final VoidCallback? onAttach;

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    _controller.clear();
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(widget.onAttach == null ? 12 : 4, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (widget.onAttach != null)
                IconButton(
                  tooltip: context.tr('发送图片或文件'),
                  onPressed: () {
                    _focusNode.unfocus();
                    widget.onAttach!();
                  },
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  color: AppColors.gold,
                  style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                ),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  // 覆盖默认的"提交后收起键盘"，方便连续发送。
                  onEditingComplete: () {},
                  onSubmitted: (_) => _send(),
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: context.tr('输入消息…'),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (context, value, _) {
                  final canSend = value.text.trim().isNotEmpty;
                  return IconButton.filled(
                    tooltip: context.tr('发送'),
                    onPressed: canSend ? _send : null,
                    icon: const Icon(Icons.arrow_upward_rounded),
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.gold,
                      foregroundColor: AppColors.onGold,
                      disabledBackgroundColor: AppColors.divider,
                      disabledForegroundColor: AppColors.disabled,
                      minimumSize: const Size(44, 44),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

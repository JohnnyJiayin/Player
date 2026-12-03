import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../viewmodels/chat_view_model.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_input_bar.dart';

/// 客服聊天页。
class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final ChatViewModel _vm;

  @override
  void initState() {
    super.initState();
    _vm = context.read<ChatViewModel>();
    _vm.enterChat();
  }

  @override
  void dispose() {
    _vm.leaveChat();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final messages = context.watch<ChatViewModel>().messages;

    return Scaffold(
      // 默认 true：键盘弹出时 body 缩小，输入框跟着上移。
      resizeToAvoidBottomInset: true,
      appBar: AppBar(title: const Text('联系客服')),
      body: Column(
        children: [
          const Divider(),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusScope.of(context).unfocus(),
              child: ListView.builder(
                reverse: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                itemCount: messages.length,
                itemBuilder: (context, index) {
                  // reverse: true，index 0 在最底部，对应最新一条。
                  final m = messages[messages.length - 1 - index];
                  return ChatBubble(
                    key: ValueKey(m.id),
                    message: m,
                    onRetry: m.status == MessageStatus.failed
                        ? () => _vm.resend(m.id)
                        : null,
                  );
                },
              ),
            ),
          ),
          ChatInputBar(onSend: _vm.send),
        ],
      ),
    );
  }
}

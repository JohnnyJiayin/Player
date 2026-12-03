import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../theme/app_theme.dart';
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
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _vm = context.read<ChatViewModel>();
    _vm.enterChat();
    _scroll.addListener(_maybeLoadOlder);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _vm.leaveChat();
    super.dispose();
  }

  /// 离顶部还有这么远时就开始加载更早的消息。
  static const _loadOlderThreshold = 200.0;

  /// 接近顶部时加载更早的消息。消息太少、一屏放得下时也会触发（否则滑不动就加载不了）。
  void _maybeLoadOlder() {
    if (!mounted || !_scroll.hasClients) return;
    // reverse: true，列表顶部（最早的消息）是 maxScrollExtent 一侧。
    if (_scroll.position.extentAfter < _loadOlderThreshold) _vm.loadOlder();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ChatViewModel>();
    final messages = vm.messages;
    final loading = vm.isLoadingHistory;
    if (vm.hasMoreHistory && !loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadOlder());
    }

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
                controller: _scroll,
                reverse: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                itemCount: messages.length + (loading ? 1 : 0),
                itemBuilder: (context, index) {
                  // 最后一项在最顶部：加载更早消息的指示。
                  if (index == messages.length) return const _HistoryLoadingIndicator();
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

class _HistoryLoadingIndicator extends StatelessWidget {
  const _HistoryLoadingIndicator();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      key: Key('chat.loadingHistory'),
      padding: EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold),
        ),
      ),
    );
  }
}

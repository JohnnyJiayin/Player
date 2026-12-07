import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_message.dart';
import '../theme/app_theme.dart';
import '../viewmodels/admin_inbox_view_model.dart';
import '../viewmodels/chat_view_model.dart';
import '../widgets/account_menu.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_input_bar.dart';

/// 聊天页。
///
/// 普通用户：自己和客服的会话，右上角菜单可以退出登录、注销账号（L-06、L-07）。
/// 管理员：从会话列表点进来的某个用户的会话（M-02），传 [title] 和 [conversationId]。
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, this.title, this.conversationId});

  /// 标题；不传是“联系客服”。管理员进来时是用户名。
  final String? title;

  /// 管理员打开的会话 id；普通用户不传。
  final String? conversationId;

  static const userDeletedMessage = '该用户已注销账号';

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final ChatViewModel _vm;
  final _scroll = ScrollController();
  StreamSubscription<String>? _deletedSub;

  @override
  void initState() {
    super.initState();
    _vm = context.read<ChatViewModel>();
    _vm.enterChat();
    _scroll.addListener(_maybeLoadOlder);
    final conversationId = widget.conversationId;
    if (conversationId != null) {
      // 管理员正看着的会话被删了（用户注销）：回到会话列表。
      _deletedSub = context.read<AdminInboxViewModel>().deletedConversations.listen((id) {
        if (id != conversationId || !mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text(ChatPage.userDeletedMessage)));
      });
    }
  }

  @override
  void dispose() {
    _deletedSub?.cancel();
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
      appBar: AppBar(
        title: Text(widget.title ?? '联系客服'),
        actions: [
          if (widget.conversationId == null) ...const [AccountMenuButton(), SizedBox(width: 4)],
        ],
      ),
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
                    // 管理员看到的对方是用户，不是客服。
                    peerIsUser: widget.conversationId != null,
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

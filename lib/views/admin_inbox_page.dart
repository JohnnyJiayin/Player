import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_language.dart';
import '../models/conversation_summary.dart';
import '../theme/app_theme.dart';
import '../viewmodels/admin_inbox_view_model.dart';
import '../widgets/account_menu.dart';
import '../widgets/chat_bubble.dart' show formatMessageTime;
import 'chat_page.dart';

/// 管理员的会话列表（M-01）：所有用户的会话，按最新消息时间排序，带未读角标（M-03）。
class AdminInboxPage extends StatefulWidget {
  const AdminInboxPage({super.key});

  @override
  State<AdminInboxPage> createState() => _AdminInboxPageState();
}

class _AdminInboxPageState extends State<AdminInboxPage> {
  late final AdminInboxViewModel _vm;
  final _scroll = ScrollController();

  /// 离底部还有这么远时就开始加载下一页。
  static const _loadMoreThreshold = 200.0;

  @override
  void initState() {
    super.initState();
    _vm = context.read<AdminInboxViewModel>();
    _scroll.addListener(_maybeLoadMore);
    // 每次进来都拉一次最新的列表。
    _vm.refresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!mounted || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < _loadMoreThreshold) _vm.loadMore();
  }

  Future<void> _open(ConversationSummary c) async {
    _vm.open(c.id);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(title: c.userName, conversationId: c.id),
      ),
    );
    _vm.close();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<AdminInboxViewModel>();
    final conversations = vm.conversations;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('客服会话')),
        actions: const [AccountMenuButton(), SizedBox(width: 4)],
      ),
      body: Column(
        children: [
          const Divider(),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.gold,
              onRefresh: vm.refresh,
              child: conversations.isEmpty
                  ? const _EmptyInbox()
                  : ListView.separated(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: conversations.length + (vm.isLoadingMore ? 1 : 0),
                      separatorBuilder: (_, _) => const Divider(indent: 76),
                      itemBuilder: (context, index) {
                        if (index == conversations.length) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.gold,
                                ),
                              ),
                            ),
                          );
                        }
                        final c = conversations[index];
                        return _ConversationTile(
                          key: ValueKey(c.id),
                          conversation: c,
                          onTap: () => _open(c),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyInbox extends StatelessWidget {
  const _EmptyInbox();

  @override
  Widget build(BuildContext context) {
    // 用可以滚动的列表撑满，空的时候也能下拉刷新。
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: constraints.maxHeight,
            child: Center(
              child: Text(
                context.tr('还没有用户发来消息'),
                style: Theme.of(context)
                    .textTheme
                    .bodyLarge
                    ?.copyWith(color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({super.key, required this.conversation, required this.onTap});

  final ConversationSummary conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = conversation;
    final textTheme = Theme.of(context).textTheme;
    final hasUnread = c.unreadCount > 0;
    final time = c.lastMessageAt;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.gold,
              child: Text(c.userName.characters.first),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium,
                        ),
                      ),
                      if (time != null)
                        Text(
                          formatMessageTime(context, time),
                          style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.lastMessageText ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            color: hasUnread ? AppColors.textPrimary : AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (hasUnread) ...[
                        const SizedBox(width: 8),
                        Badge(
                          key: Key('inbox.unread.${c.id}'),
                          label: Text(c.unreadCount > 99 ? '99+' : '${c.unreadCount}'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

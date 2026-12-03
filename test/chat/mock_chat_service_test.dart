import 'package:bt_remote/services/mock_chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Mock 也分页：每次加载一页更早的消息，加载完就没有更多', (tester) async {
    final s = MockChatService(failureRate: 0, olderMessageCount: 20, pageSize: 15);
    final initial = s.messages.length;
    expect(s.hasMoreHistory, isTrue);

    final f = s.loadOlder();
    expect(s.isLoadingHistory, isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    await f;
    expect(s.isLoadingHistory, isFalse);
    expect(s.messages.length, initial + 15);
    expect(s.messages.first.text, startsWith('历史消息 6'));
    expect(s.hasMoreHistory, isTrue);

    final g = s.loadOlder();
    await tester.pump(const Duration(milliseconds: 500));
    await g;
    expect(s.messages.length, initial + 20);
    expect(s.messages.first.text, startsWith('历史消息 1：'));
    expect(s.hasMoreHistory, isFalse);

    // 时间从旧到新。
    for (var i = 1; i < s.messages.length; i++) {
      expect(s.messages[i].timestamp.isBefore(s.messages[i - 1].timestamp), isFalse);
    }
    s.dispose();
  });
}

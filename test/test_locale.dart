import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Existing UI assertions use the Simplified Chinese copy.
void useChineseLocale() {
  final dispatcher = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
  dispatcher.localesTestValue = const [Locale('zh', 'CN')];
  addTearDown(dispatcher.clearLocalesTestValue);
}

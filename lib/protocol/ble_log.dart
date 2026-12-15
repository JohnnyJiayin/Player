import 'package:flutter/foundation.dart';

import '../feature_flags.dart';

/// 一条 BLE 日志。
@immutable
class BleLogEntry {
  const BleLogEntry(this.time, this.text);

  final DateTime time;
  final String text;

  /// `HH:mm:ss.SSS 文字`，复制出去时用。
  @override
  String toString() {
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = time.millisecond.toString().padLeft(3, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.$ms $text';
  }
}

/// 联调用的 BLE 日志：App 发出和收到的原始字节、丢掉的帧和原因、连接和握手结果。
///
/// 只在 [FeatureFlags.bleLog] 打开时记录（`--dart-define=BLE_LOG=true`）；主页标题栏的“BLE 日志”按钮打开日志页。
/// 只保留最近 [maxEntries] 条，同时打印到控制台（`adb logcat | grep BLE`）。
class BleLog extends ChangeNotifier {
  BleLog({this.maxEntries = 500, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// App 用的那一份。没打开开关时为 null，什么都不记。
  static final BleLog? shared = FeatureFlags.bleLog ? BleLog() : null;

  final int maxEntries;
  final DateTime Function() _clock;
  final List<BleLogEntry> _entries = [];

  /// 按时间先后，最新的在最后。
  List<BleLogEntry> get entries => List.unmodifiable(_entries);

  void add(String text) {
    _entries.add(BleLogEntry(_clock(), text));
    if (_entries.length > maxEntries) _entries.removeRange(0, _entries.length - maxEntries);
    debugPrint('BLE $text');
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  /// 全部日志，一行一条，复制给硬件看。
  String export() => _entries.join('\n');
}

/// 联调用：日志页上的调试按钮，手动给当前设备发查询指令，回复和检验结果记进 [BleLog]。
abstract interface class BleDebugCommands {
  /// 发 GET_DEVICE_INFO，按建立控制时的规则检验（状态码、长度、取值、型号、协议版本）。
  Future<void> debugGetDeviceInfo();

  /// 发 GET_STATE，检验状态码、长度和每个字段的取值。
  Future<void> debugGetState();
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'device_history_store.dart';

/// 用 shared_preferences 保存历史设备，卸载 App 前一直保留（D-06）。
class SharedPrefsDeviceHistoryStore implements DeviceHistoryStore {
  SharedPrefsDeviceHistoryStore({Future<SharedPreferences>? prefs, this.key = storageKey})
      : _prefs = prefs ?? SharedPreferences.getInstance();

  /// v2 按系统设备标识保存（协议 v0.2：设备没有序列号）。v1 的记录不再读取。
  static const storageKey = 'device_history.v2';

  /// 实际用的存储键。模拟设备用另一个键，不和真机的历史设备混在一起。
  final String key;

  final Future<SharedPreferences> _prefs;

  @override
  Future<List<DeviceHistoryEntry>> load() async {
    final raw = (await _prefs).getString(key);
    if (raw == null) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    return sortByRecent(decoded.map(DeviceHistoryEntry.fromJson).nonNulls);
  }

  @override
  Future<void> upsert(DeviceHistoryEntry entry) async {
    final byId = {for (final e in await load()) e.deviceId: e};
    byId[entry.deviceId] = entry;
    final list = sortByRecent(byId.values).map((e) => e.toJson()).toList();
    await (await _prefs).setString(key, jsonEncode(list));
  }
}

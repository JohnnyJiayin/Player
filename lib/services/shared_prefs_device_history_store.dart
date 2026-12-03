import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'device_history_store.dart';

/// 用 shared_preferences 保存历史设备，卸载 App 前一直保留（D-06）。
class SharedPrefsDeviceHistoryStore implements DeviceHistoryStore {
  SharedPrefsDeviceHistoryStore({Future<SharedPreferences>? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance();

  static const storageKey = 'device_history.v1';

  final Future<SharedPreferences> _prefs;

  @override
  Future<List<DeviceHistoryEntry>> load() async {
    final raw = (await _prefs).getString(storageKey);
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
    final byserial = {for (final e in await load()) e.serialNumber: e};
    byserial[entry.serialNumber] = entry;
    final list = sortByRecent(byserial.values).map((e) => e.toJson()).toList();
    await (await _prefs).setString(storageKey, jsonEncode(list));
  }
}

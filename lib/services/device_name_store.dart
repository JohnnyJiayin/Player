import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 用户给设备设置的本地名称（PRD D-10），按系统设备标识保存，只在本机使用。
abstract class DeviceNameStore {
  /// 设备标识 → 本地名称。
  Future<Map<String, String>> load();

  /// [localName] 为 null 时删除这台设备的本地名称。
  Future<void> save(String deviceId, String? localName);
}

/// 内存实现：测试用，App 重启后不保留。
class InMemoryDeviceNameStore implements DeviceNameStore {
  InMemoryDeviceNameStore([Map<String, String> initial = const {}])
      : _names = {...initial};

  final Map<String, String> _names;

  @override
  Future<Map<String, String>> load() async => Map.of(_names);

  @override
  Future<void> save(String deviceId, String? localName) async {
    if (localName == null) {
      _names.remove(deviceId);
    } else {
      _names[deviceId] = localName;
    }
  }
}

/// 用 shared_preferences 保存，卸载 App 前一直保留。
class SharedPrefsDeviceNameStore implements DeviceNameStore {
  SharedPrefsDeviceNameStore({Future<SharedPreferences>? prefs, this.key = storageKey})
      : _prefs = prefs ?? SharedPreferences.getInstance();

  static const storageKey = 'device_local_names.v1';

  /// 实际用的存储键。模拟设备用另一个键。
  final String key;

  final Future<SharedPreferences> _prefs;

  @override
  Future<Map<String, String>> load() async {
    final raw = (await _prefs).getString(key);
    if (raw == null) return {};
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return {};
    }
    if (decoded is! Map) return {};
    return {
      for (final MapEntry(:key, :value) in decoded.entries)
        if (key is String && value is String && value.isNotEmpty) key: value,
    };
  }

  @override
  Future<void> save(String deviceId, String? localName) async {
    final names = await load();
    if (localName == null) {
      names.remove(deviceId);
    } else {
      names[deviceId] = localName;
    }
    await (await _prefs).setString(key, jsonEncode(names));
  }
}

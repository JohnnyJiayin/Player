import 'package:flutter/foundation.dart';

/// 一条历史设备记录（PRD D-06）。按系统设备标识区分设备（设备没有序列号）。
@immutable
class DeviceHistoryEntry {
  const DeviceHistoryEntry({
    required this.deviceId,
    required this.name,
    required this.lastUsedAt,
  });

  /// 系统设备标识（见 `Device.id`），只在本机使用。
  final String deviceId;

  /// 蓝牙名称。用户设置的本地名称另外保存，见 `DeviceNameStore`。
  final String name;
  final DateTime lastUsedAt;

  Map<String, Object> toJson() => {
        'id': deviceId,
        'name': name,
        'lastUsedAt': lastUsedAt.toUtc().toIso8601String(),
      };

  /// 格式不对时返回 null（跳过这一条，不影响其他记录）。
  static DeviceHistoryEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final at = DateTime.tryParse('${json['lastUsedAt']}');
    if (id is! String || id.isEmpty || name is! String || at == null) {
      return null;
    }
    return DeviceHistoryEntry(deviceId: id, name: name, lastUsedAt: at);
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceHistoryEntry &&
      other.deviceId == deviceId &&
      other.name == name &&
      other.lastUsedAt.isAtSameMomentAs(lastUsedAt);

  @override
  int get hashCode =>
      Object.hash(deviceId, name, lastUsedAt.millisecondsSinceEpoch);

  @override
  String toString() => 'DeviceHistoryEntry($deviceId, $name, $lastUsedAt)';
}

/// 本机记住的历史设备（D-06）。放在 Service 层：Mock 和以后的 BLE 版 DeviceService 共用。
abstract class DeviceHistoryStore {
  /// 全部记录，最近使用的在前。
  Future<List<DeviceHistoryEntry>> load();

  /// 按设备标识新增或更新一条记录。
  Future<void> upsert(DeviceHistoryEntry entry);
}

/// 内存实现：测试用，App 重启后不保留。
class InMemoryDeviceHistoryStore implements DeviceHistoryStore {
  InMemoryDeviceHistoryStore([Iterable<DeviceHistoryEntry> initial = const []]) {
    for (final e in initial) {
      _entries[e.deviceId] = e;
    }
  }

  final Map<String, DeviceHistoryEntry> _entries = {};

  @override
  Future<List<DeviceHistoryEntry>> load() async => sortByRecent(_entries.values);

  @override
  Future<void> upsert(DeviceHistoryEntry entry) async {
    _entries[entry.deviceId] = entry;
  }
}

List<DeviceHistoryEntry> sortByRecent(Iterable<DeviceHistoryEntry> entries) =>
    entries.toList()..sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));

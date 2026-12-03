import 'package:flutter/foundation.dart';

/// 一条历史设备记录（PRD D-06）。按序列号区分设备。
@immutable
class DeviceHistoryEntry {
  const DeviceHistoryEntry({
    required this.serialNumber,
    required this.name,
    required this.lastUsedAt,
  });

  final String serialNumber;
  final String name;
  final DateTime lastUsedAt;

  Map<String, Object> toJson() => {
        'serial': serialNumber,
        'name': name,
        'lastUsedAt': lastUsedAt.toUtc().toIso8601String(),
      };

  /// 格式不对时返回 null（跳过这一条，不影响其他记录）。
  static DeviceHistoryEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final serial = json['serial'];
    final name = json['name'];
    final at = DateTime.tryParse('${json['lastUsedAt']}');
    if (serial is! String || serial.isEmpty || name is! String || at == null) {
      return null;
    }
    return DeviceHistoryEntry(serialNumber: serial, name: name, lastUsedAt: at);
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceHistoryEntry &&
      other.serialNumber == serialNumber &&
      other.name == name &&
      other.lastUsedAt.isAtSameMomentAs(lastUsedAt);

  @override
  int get hashCode =>
      Object.hash(serialNumber, name, lastUsedAt.millisecondsSinceEpoch);

  @override
  String toString() => 'DeviceHistoryEntry($serialNumber, $name, $lastUsedAt)';
}

/// 本机记住的历史设备（D-06）。放在 Service 层：Mock 和以后的 BLE 版 DeviceService 共用。
abstract class DeviceHistoryStore {
  /// 全部记录，最近使用的在前。
  Future<List<DeviceHistoryEntry>> load();

  /// 按序列号新增或更新一条记录。
  Future<void> upsert(DeviceHistoryEntry entry);
}

/// 内存实现：测试用，App 重启后不保留。
class InMemoryDeviceHistoryStore implements DeviceHistoryStore {
  InMemoryDeviceHistoryStore([Iterable<DeviceHistoryEntry> initial = const []]) {
    for (final e in initial) {
      _entries[e.serialNumber] = e;
    }
  }

  final Map<String, DeviceHistoryEntry> _entries = {};

  @override
  Future<List<DeviceHistoryEntry>> load() async => sortByRecent(_entries.values);

  @override
  Future<void> upsert(DeviceHistoryEntry entry) async {
    _entries[entry.serialNumber] = entry;
  }
}

List<DeviceHistoryEntry> sortByRecent(Iterable<DeviceHistoryEntry> entries) =>
    entries.toList()..sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));

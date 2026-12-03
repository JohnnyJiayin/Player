import 'package:flutter/foundation.dart';

/// 一台蓝牙播放器。
@immutable
class Device {
  const Device({
    required this.id,
    required this.name,
    required this.serialNumber,
    required this.isOnline,
    required this.battery,
  }) : assert(battery >= 0 && battery <= 100);

  final String id;
  final String name;
  final String serialNumber;
  final bool isOnline;

  /// 电量，0–100。
  final int battery;

  Device copyWith({
    String? name,
    String? serialNumber,
    bool? isOnline,
    int? battery,
  }) {
    return Device(
      id: id,
      name: name ?? this.name,
      serialNumber: serialNumber ?? this.serialNumber,
      isOnline: isOnline ?? this.isOnline,
      battery: battery ?? this.battery,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Device &&
      other.id == id &&
      other.name == name &&
      other.serialNumber == serialNumber &&
      other.isOnline == isOnline &&
      other.battery == battery;

  @override
  int get hashCode => Object.hash(id, name, serialNumber, isOnline, battery);

  @override
  String toString() =>
      'Device($id, $name, online: $isOnline, battery: $battery)';
}

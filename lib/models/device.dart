import 'package:flutter/foundation.dart';

/// 设备连上了但不能控制的原因。
enum DeviceProblem {
  /// 固件不支持 App 控制（不应答，或协议版本不支持）：要用 USB 升级固件（PRD D-08）。
  firmwareUpdateRequired,

  /// 设备的协议版本比 App 新：要更新 App（协议第 8 节）。
  appUpdateRequired,
}

/// 一台蓝牙播放器。
@immutable
class Device {
  const Device({
    required this.id,
    required this.name,
    required this.isOnline,
    this.localName,
    this.problem,
  });

  /// 系统提供的设备标识：Android 为 MAC 地址，iOS 为系统分配的外设 UUID。
  ///
  /// 设备没有序列号（协议 v0.2 第 8 节、PRD D-06），所以用它区分设备。
  /// iOS 的外设 UUID 每台手机各不相同，只能在本机使用，不要上传或跨设备比较。
  final String id;

  /// 蓝牙名称（如 FORMS）。多台设备可能同名。
  final String name;
  final bool isOnline;

  /// 用户在本机设置的名称（PRD D-10）；没设置时为 null。
  final String? localName;

  /// 在线但不能控制的原因；能正常控制或离线时为 null。
  final DeviceProblem? problem;

  /// 界面上显示的名称：优先本地名称。
  String get displayName => localName ?? name;

  /// 在线并且可以下发控制指令。
  bool get canControl => isOnline && problem == null;

  Device copyWith({
    String? name,
    bool? isOnline,
    String? Function()? localName,
    DeviceProblem? Function()? problem,
  }) {
    return Device(
      id: id,
      name: name ?? this.name,
      isOnline: isOnline ?? this.isOnline,
      localName: localName != null ? localName() : this.localName,
      problem: problem != null ? problem() : this.problem,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Device &&
      other.id == id &&
      other.name == name &&
      other.isOnline == isOnline &&
      other.localName == localName &&
      other.problem == problem;

  @override
  int get hashCode => Object.hash(id, name, isOnline, localName, problem);

  @override
  String toString() => 'Device($id, $name${localName == null ? '' : ' / $localName'}, '
      'online: $isOnline${problem == null ? '' : ', ${problem!.name}'})';
}

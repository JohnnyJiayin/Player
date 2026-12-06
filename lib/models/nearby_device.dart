import 'package:flutter/foundation.dart';

/// “添加设备”页上列出的一台附近的 BLE 设备。
@immutable
class NearbyDevice {
  const NearbyDevice({
    required this.id,
    required this.name,
    this.rssi,
    this.isPlayer = false,
    this.isAdded = false,
  });

  /// 系统设备标识（Android 上是 MAC 地址，iOS 上是系统给的 UUID）。
  final String id;

  /// 蓝牙名称；广播里没有名称时是空字符串。
  final String name;

  /// 信号强度（dBm）。
  final int? rssi;

  /// 名称是 FORMS：大概率是我们的播放器，列表里排在最前面。是不是真的要连上握手才知道。
  final bool isPlayer;

  /// 已经在“我的设备”里。
  final bool isAdded;

  bool get hasName => name.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is NearbyDevice &&
      other.id == id &&
      other.name == name &&
      other.rssi == rssi &&
      other.isPlayer == isPlayer &&
      other.isAdded == isAdded;

  @override
  int get hashCode => Object.hash(id, name, rssi, isPlayer, isAdded);

  @override
  String toString() => 'NearbyDevice($id, $name, $rssi${isPlayer ? ', player' : ''}${isAdded ? ', added' : ''})';
}

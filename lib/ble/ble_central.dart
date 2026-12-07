import 'package:flutter/foundation.dart';

/// 手机蓝牙的状态。
enum BleAdapterState {
  unknown,

  /// 这台手机不支持 BLE。
  unavailable,

  /// 用户没给蓝牙权限。
  unauthorized,
  turningOn,
  on,
  turningOff,
  off,
}

enum BleConnectionState { connected, disconnected }

/// 一台蓝牙设备：系统里已经连上的（PRD D-01），或扫描到的（#74）。
@immutable
class BleDevice {
  const BleDevice({required this.id, required this.name, this.rssi});

  /// Android 上是 MAC 地址，iOS 上是系统给的 UUID。
  final String id;

  /// 蓝牙名称；广播里没有名称时是空字符串。
  final String name;

  /// 信号强度（dBm），扫描到的设备才有。
  final int? rssi;

  @override
  bool operator ==(Object other) =>
      other is BleDevice && other.id == id && other.name == name && other.rssi == rssi;

  @override
  int get hashCode => Object.hash(id, name, rssi);

  @override
  String toString() => 'BleDevice($id, $name, $rssi)';
}

@immutable
class BleConnectionEvent {
  const BleConnectionEvent(this.deviceId, this.state);

  final String deviceId;
  final BleConnectionState state;
}

/// BLE 操作失败。[message] 可以直接显示给用户。
class BleException implements Exception {
  const BleException(this.message);

  final String message;

  @override
  String toString() => 'BleException: $message';
}

/// 设备已断开，不能再写。
class BleDisconnectedException extends BleException {
  const BleDisconnectedException() : super('设备已断开');
}

/// 用户没给蓝牙权限（Android 12+ 的“附近的设备”，iOS 的蓝牙权限）。
class BlePermissionException extends BleException {
  const BlePermissionException() : super('没有蓝牙权限');
}

/// 设备上没有透传服务或特征值：不是我们的播放器。
class BleServiceNotFoundException extends BleException {
  const BleServiceNotFoundException() : super('不是我们的播放器（缺少透传服务）');
}

/// 对 flutter_blue_plus 的一层薄封装，只暴露本 App 要用的操作。
///
/// 上层（[BleProtocolTransport] 等）只依赖这个抽象类，测试里换成假的。
/// UUID 一律用字符串（不区分大小写）。
abstract class BleCentral {
  /// 当前蓝牙状态，订阅时先给出当前值。
  Stream<BleAdapterState> get adapterState;

  /// 系统里已连接、并且带有 [serviceUuids] 服务的设备。
  ///
  /// iOS 只能按服务 UUID 查（不传查不到）。Android 不按服务过滤，会返回系统里所有已连接的
  /// BLE 设备，是不是我们的播放器由上层握手识别（控制协议第 8 节）。
  Future<List<BleDevice>> systemDevices({required List<String> serviceUuids});

  /// 扫描附近所有在广播的 BLE 设备（不按名称过滤，是不是我们的播放器由上层判断）。
  ///
  /// 开始监听时开始扫描；同一台设备可能报多次（名称或信号强度变了时），上层按 [BleDevice.id] 去重；
  /// 到 [timeout] 自动停止并结束流，取消监听也会停止扫描。系统同一时间只能有一个扫描。
  /// 没有权限时流里报 [BlePermissionException]，其他失败报 [BleException]，然后结束。
  /// Android 12+ 第一次扫描时系统会弹出“附近的设备”权限请求。
  Stream<BleDevice> scan({required Duration timeout});

  /// 所有设备的连接/断开事件。
  Stream<BleConnectionEvent> get connectionEvents;

  /// 连接设备。Android 12+ 首次调用时系统会弹出“附近的设备”权限请求。
  Future<void> connect(String deviceId, {Duration timeout = const Duration(seconds: 15)});

  Future<void> disconnect(String deviceId);

  /// 发现服务。连接后、读写特征值前调用一次。
  Future<void> discoverServices(String deviceId);

  /// 特征值的通知数据。先订阅这个流，再 [setNotify] 打开通知，才不会漏数据。
  Stream<Uint8List> notifications(String deviceId, String serviceUuid, String characteristicUuid);

  Future<void> setNotify(
    String deviceId,
    String serviceUuid,
    String characteristicUuid, {
    required bool enabled,
  });

  /// Write Without Response。
  Future<void> writeWithoutResponse(
    String deviceId,
    String serviceUuid,
    String characteristicUuid,
    Uint8List data,
  );
}

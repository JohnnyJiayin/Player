import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_central.dart';

/// [BleCentral] 的真实实现。整个 App 只有这个文件 import flutter_blue_plus。
///
/// 权限：Android 12+ 的 BLUETOOTH_CONNECT / BLUETOOTH_SCAN 由 flutter_blue_plus 在第一次
/// 连接时自动申请；iOS 第一次用蓝牙时系统弹窗（文案见 Info.plist 的
/// NSBluetoothAlwaysUsageDescription）。用户拒绝后 [adapterState] 是 unauthorized。
class FlutterBluePlusCentral implements BleCentral {
  /// 已发现的服务，按设备 id 存。
  final Map<String, List<BluetoothService>> _services = {};

  @override
  Stream<BleAdapterState> get adapterState => FlutterBluePlus.adapterState.map(_adapterState);

  static BleAdapterState _adapterState(BluetoothAdapterState s) => switch (s) {
        BluetoothAdapterState.unknown => BleAdapterState.unknown,
        BluetoothAdapterState.unavailable => BleAdapterState.unavailable,
        BluetoothAdapterState.unauthorized => BleAdapterState.unauthorized,
        BluetoothAdapterState.turningOn => BleAdapterState.turningOn,
        BluetoothAdapterState.on => BleAdapterState.on,
        BluetoothAdapterState.turningOff => BleAdapterState.turningOff,
        BluetoothAdapterState.off => BleAdapterState.off,
      };

  @override
  Future<List<BleDevice>> systemDevices({required List<String> serviceUuids}) async {
    final devices = await _guard(
      () => FlutterBluePlus.systemDevices([for (final u in serviceUuids) Guid(u)]),
    );
    return [
      for (final d in devices)
        BleDevice(id: d.remoteId.str, name: d.platformName.isEmpty ? '未知设备' : d.platformName),
    ];
  }

  @override
  Stream<BleConnectionEvent> get connectionEvents =>
      FlutterBluePlus.events.onConnectionStateChanged.map(
        (e) => BleConnectionEvent(
          e.device.remoteId.str,
          e.connectionState == BluetoothConnectionState.connected
              ? BleConnectionState.connected
              : BleConnectionState.disconnected,
        ),
      );

  @override
  Future<void> connect(String deviceId, {Duration timeout = const Duration(seconds: 15)}) =>
      _guard(() => BluetoothDevice.fromId(deviceId).connect(timeout: timeout));

  @override
  Future<void> disconnect(String deviceId) async {
    _services.remove(deviceId);
    await _guard(() => BluetoothDevice.fromId(deviceId).disconnect());
  }

  @override
  Future<void> discoverServices(String deviceId) async {
    _services[deviceId] = await _guard(() => BluetoothDevice.fromId(deviceId).discoverServices());
  }

  @override
  Stream<Uint8List> notifications(String deviceId, String serviceUuid, String characteristicUuid) =>
      _characteristic(deviceId, serviceUuid, characteristicUuid)
          .onValueReceived
          .map(Uint8List.fromList);

  @override
  Future<void> setNotify(
    String deviceId,
    String serviceUuid,
    String characteristicUuid, {
    required bool enabled,
  }) =>
      _guard(() => _characteristic(deviceId, serviceUuid, characteristicUuid).setNotifyValue(enabled));

  @override
  Future<void> writeWithoutResponse(
    String deviceId,
    String serviceUuid,
    String characteristicUuid,
    Uint8List data,
  ) =>
      _guard(() => _characteristic(deviceId, serviceUuid, characteristicUuid)
          .write(data, withoutResponse: true));

  BluetoothCharacteristic _characteristic(String deviceId, String serviceUuid, String charUuid) {
    final services = _services[deviceId];
    if (services == null) throw const BleException('还没发现服务');
    final s = Guid(serviceUuid);
    final c = Guid(charUuid);
    for (final service in services) {
      if (service.uuid != s) continue;
      for (final ch in service.characteristics) {
        if (ch.uuid == c) return ch;
      }
    }
    throw const BleException('不是我们的播放器（缺少透传服务）');
  }

  static Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FlutterBluePlusException catch (e) {
      throw BleException('蓝牙操作失败：${e.description ?? e.code}');
    } on TimeoutException {
      throw const BleException('连接超时');
    }
  }
}

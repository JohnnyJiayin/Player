import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_central.dart';

/// [BleCentral] 的真实实现。整个 App 只有这个文件 import flutter_blue_plus。
///
/// 权限：Android 12+ 的 BLUETOOTH_CONNECT / BLUETOOTH_SCAN 由 flutter_blue_plus 在第一次
/// 连接、扫描时自动申请，被拒绝时这里抛 [BlePermissionException]；iOS 第一次用蓝牙时系统弹窗（文案见 Info.plist 的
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
  Stream<BleDevice> scan({required Duration timeout}) {
    late final StreamController<BleDevice> controller;
    StreamSubscription<List<ScanResult>>? results;
    StreamSubscription<bool>? scanning;
    // 每台设备上次报的内容：onScanResults 每次给的是到目前为止的全部结果，只报有变化的。
    final reported = <String, BleDevice>{};
    var stopped = false;

    Future<void> stop() async {
      if (stopped) return;
      stopped = true;
      await results?.cancel();
      await scanning?.cancel();
      try {
        if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
      } catch (_) {
        // 蓝牙已经关了等：扫描本来就停了。
      }
    }

    controller = StreamController<BleDevice>(
      onListen: () async {
        try {
          // 先订阅结果再开始扫描，第一批结果也不会漏。
          results = FlutterBluePlus.onScanResults.listen((list) {
            for (final r in list) {
              final advName = r.advertisementData.advName;
              final device = BleDevice(
                id: r.device.remoteId.str,
                name: advName.isNotEmpty ? advName : r.device.platformName,
                rssi: r.rssi,
              );
              if (reported[device.id] == device || controller.isClosed) continue;
              reported[device.id] = device;
              controller.add(device);
            }
          });
          await _guard(() => FlutterBluePlus.startScan(
                timeout: timeout,
                // Android 12+ 声明了 neverForLocation，扫描不需要打开定位；
                // Android 11 及以下定位没开时扫不到设备，App 照常显示未连接引导。
                androidCheckLocationServices: false,
              ));
          if (stopped) return;
          // 到时间（或蓝牙被关掉）扫描停止时，结束这条流。
          scanning = FlutterBluePlus.isScanning.where((on) => !on).listen((_) async {
            await stop();
            if (!controller.isClosed) await controller.close();
          });
        } on BleException catch (e) {
          await stop();
          if (!controller.isClosed) {
            controller.addError(e);
            await controller.close();
          }
        }
      },
      onCancel: stop,
    );
    return controller.stream;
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
    throw const BleServiceNotFoundException();
  }

  static bool _isPermissionError(String? message) =>
      message != null && message.toLowerCase().contains('permission');

  static Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FlutterBluePlusException catch (e) {
      if (_isPermissionError(e.description)) throw const BlePermissionException();
      throw BleException('蓝牙操作失败：${e.description ?? e.code}');
    } on PlatformException catch (e) {
      // Android 上权限被拒绝时，插件直接报 PlatformException：
      // “Permission android.permission.BLUETOOTH_SCAN required ...”。
      if (_isPermissionError(e.message)) throw const BlePermissionException();
      throw BleException('蓝牙操作失败：${e.message ?? e.code}');
    } on TimeoutException {
      throw const BleException('连接超时');
    }
  }
}

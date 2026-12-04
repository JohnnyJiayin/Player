import 'dart:async';
import 'dart:typed_data';

import 'package:bt_remote/ble/ble_central.dart';
import 'package:bt_remote/protocol/simulated_dsp.dart';

/// 假的 BleCentral：记录调用顺序；RX 写入转给 [SimulatedDsp]，DSP 的回包作为 TX 通知发出。
/// 和真机一样：TX 通知没打开之前，设备发的数据收不到。
class FakeBleCentral implements BleCentral {
  FakeBleCentral({SimulatedDsp? dsp}) : dsp = dsp ?? SimulatedDsp() {
    _dspSub = this.dsp.incoming.listen((bytes) {
      if (_notifyOn) _notify.add(bytes);
    });
  }

  final SimulatedDsp dsp;
  late final StreamSubscription<Uint8List> _dspSub;

  final List<String> calls = [];
  final _adapter = StreamController<BleAdapterState>.broadcast();
  final _events = StreamController<BleConnectionEvent>.broadcast();
  final _notify = StreamController<Uint8List>.broadcast();
  bool _connected = false;
  bool _notifyOn = false;

  /// 连接时失败。
  BleException? connectError;

  @override
  Stream<BleAdapterState> get adapterState => _adapter.stream;

  void setAdapterState(BleAdapterState s) => _adapter.add(s);

  @override
  Future<List<BleDevice>> systemDevices({required List<String> serviceUuids}) async => const [];

  @override
  Stream<BleDevice> scan({required String name, required Duration timeout}) => const Stream.empty();

  @override
  Stream<BleConnectionEvent> get connectionEvents => _events.stream;

  @override
  Future<void> connect(String deviceId, {Duration timeout = const Duration(seconds: 15)}) async {
    calls.add('connect');
    if (connectError != null) throw connectError!;
    _connected = true;
    _events.add(BleConnectionEvent(deviceId, BleConnectionState.connected));
  }

  @override
  Future<void> disconnect(String deviceId) async {
    calls.add('disconnect');
    dropConnection(deviceId);
  }

  /// 设备那边断开（关机、走远）。
  void dropConnection(String deviceId) {
    if (!_connected) return;
    _connected = false;
    _notifyOn = false;
    _events.add(BleConnectionEvent(deviceId, BleConnectionState.disconnected));
  }

  @override
  Future<void> discoverServices(String deviceId) async {
    calls.add('discover');
    if (!_connected) throw const BleDisconnectedException();
  }

  @override
  Stream<Uint8List> notifications(String deviceId, String serviceUuid, String characteristicUuid) {
    calls.add('listen:$characteristicUuid');
    return _notify.stream;
  }

  @override
  Future<void> setNotify(String deviceId, String serviceUuid, String characteristicUuid,
      {required bool enabled}) async {
    calls.add('notify:$characteristicUuid:$enabled');
    if (!_connected) throw const BleDisconnectedException();
    _notifyOn = enabled;
  }

  @override
  Future<void> writeWithoutResponse(
      String deviceId, String serviceUuid, String characteristicUuid, Uint8List data) async {
    calls.add('write:$characteristicUuid');
    if (!_connected) throw const BleDisconnectedException();
    await dsp.write(data);
  }

  Future<void> dispose() async {
    await _dspSub.cancel();
    dsp.dispose();
    await _adapter.close();
    await _events.close();
    await _notify.close();
  }
}

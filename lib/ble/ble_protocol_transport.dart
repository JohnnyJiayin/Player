import 'dart:async';
import 'dart:typed_data';

import '../protocol/protocol_transport.dart';
import 'ble_central.dart';
import 'ble_uuids.dart';

/// 基于 BLE 透传的 [ProtocolTransport]（控制协议第 2 节）。
///
/// 用 [open] 建立：连接 → 发现服务 → 订阅并打开 TX 通知 → 之后才能写 RX。
/// 设备断开后 [incoming] 结束，[write] 抛 [BleDisconnectedException]。
class BleProtocolTransport implements ProtocolTransport {
  BleProtocolTransport._(this._central, this.deviceId, this._ids);

  final BleCentral _central;
  final String deviceId;
  final BleServiceIds _ids;

  final _incoming = StreamController<Uint8List>.broadcast();
  StreamSubscription<Uint8List>? _notifySub;
  StreamSubscription<BleConnectionEvent>? _connectionSub;
  bool _connected = false;

  /// 连上 [deviceId] 并准备好收发。失败时会断开连接再抛出。
  ///
  /// [ids] 不传时用 [BleServiceIds.transparent]（UUID 到之前会抛 [UnimplementedError]）。
  static Future<BleProtocolTransport> open(
    BleCentral central,
    String deviceId, {
    BleServiceIds? ids,
    Duration connectTimeout = const Duration(seconds: 15),
  }) async {
    final t = BleProtocolTransport._(central, deviceId, ids ?? BleServiceIds.transparent());
    try {
      await t._open(connectTimeout);
    } catch (_) {
      await t.close();
      rethrow;
    }
    return t;
  }

  Future<void> _open(Duration connectTimeout) async {
    _connectionSub = _central.connectionEvents
        .where((e) => e.deviceId == deviceId && e.state == BleConnectionState.disconnected)
        .listen((_) => _onDisconnected());
    await _central.connect(deviceId, timeout: connectTimeout);
    _connected = true;
    await _central.discoverServices(deviceId);
    // 先订阅再打开通知，设备的第一包数据也不会漏。
    _notifySub = _central
        .notifications(deviceId, _ids.service, _ids.tx)
        .listen(_incoming.add, onError: _incoming.addError);
    await _central.setNotify(deviceId, _ids.service, _ids.tx, enabled: true);
  }

  bool get isConnected => _connected;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> write(Uint8List bytes) async {
    if (!_connected) throw const BleDisconnectedException();
    await _central.writeWithoutResponse(deviceId, _ids.service, _ids.rx, bytes);
  }

  void _onDisconnected() {
    if (!_connected && _incoming.isClosed) return;
    _connected = false;
    _notifySub?.cancel();
    _notifySub = null;
    if (!_incoming.isClosed) _incoming.close();
  }

  /// 断开连接并结束 [incoming]。
  Future<void> close() async {
    final wasConnected = _connected;
    _connected = false;
    await _notifySub?.cancel();
    _notifySub = null;
    await _connectionSub?.cancel();
    _connectionSub = null;
    if (!_incoming.isClosed) await _incoming.close();
    if (wasConnected) {
      try {
        await _central.disconnect(deviceId);
      } on BleException {
        // 已经断了。
      }
    }
  }
}

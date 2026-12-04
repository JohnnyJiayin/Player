import 'dart:typed_data';

import 'protocol_constants.dart';

/// App 和设备之间的一条透传通道（第 2 节）。
///
/// 真实实现基于 BLE：透传 Service 是 [Protocol.serviceUuid]，
/// [write] 写 RX 特征值 [Protocol.rxUuid]（Write Without Response），
/// [incoming] 是 TX 特征值 [Protocol.txUuid] 的 Notify。实现方负责在 [incoming] 可用之前先打开 Notify。
///
/// 测试和联调前开发用 [SimulatedDsp]。
abstract class ProtocolTransport {
  /// 设备发来的数据。按协议每次通知是一个完整的帧，但接收方不应依赖这一点。
  Stream<Uint8List> get incoming;

  /// 发送一帧。通道断开时抛异常。
  Future<void> write(Uint8List bytes);
}

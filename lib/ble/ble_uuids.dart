import '../protocol/protocol_constants.dart';

/// 一组透传 UUID。正式代码用 [BleServiceIds.transparent]，测试里随便给。
class BleServiceIds {
  const BleServiceIds({required this.service, required this.rx, required this.tx});

  /// 硬件方给的透传 UUID（协议 v0.2 第 2 节，见 [Protocol.serviceUuid]）。
  ///
  /// FFE0 是很多蓝牙模块通用的 UUID，只凭它不能认定是我方设备：
  /// 还要看蓝牙名称是不是 [Protocol.deviceName]，最后用 GET_DEVICE_INFO 确认。
  static const transparent = BleServiceIds(
    service: Protocol.serviceUuid,
    rx: Protocol.rxUuid,
    tx: Protocol.txUuid,
  );

  final String service;
  final String rx;
  final String tx;
}

/// 透传服务和特征值的 UUID（控制协议 v0.2 第 2 节，硬件方 2026-12-04 提供，见 #2 Q8）。
///
/// FFE0 是很多蓝牙模块通用的 UUID，只凭它不能认定是我方设备：
/// 还要看蓝牙名称是不是 FORMS，最后用 GET_DEVICE_INFO 确认（#23）。
abstract final class BleUuids {
  /// 透传服务。
  static const service = '0000FFE0-0000-1000-8000-00805F9B34FB';

  /// RX：App 写入（Write Without Response）。
  static const rx = '0000FFE2-0000-1000-8000-00805F9B34FB';

  /// TX：设备通知（Notify）。
  static const tx = '0000FFE1-0000-1000-8000-00805F9B34FB';
}

/// 一组透传 UUID。正式代码用 [BleServiceIds.transparent]，测试里随便给。
class BleServiceIds {
  const BleServiceIds({required this.service, required this.rx, required this.tx});

  /// 硬件方给的透传 UUID（[BleUuids]）。
  static const transparent = BleServiceIds(service: BleUuids.service, rx: BleUuids.rx, tx: BleUuids.tx);

  final String service;
  final String rx;
  final String tx;
}

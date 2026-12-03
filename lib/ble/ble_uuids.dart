/// 透传服务和特征值的 UUID（控制协议第 2 节）。
///
/// 硬件方还没提供（见 #2 Q8）。拿到之前读取这些值会直接抛错，
/// 防止误用占位值连到别的设备上。拿到后把下面三个 getter 换成常量即可。
abstract final class BleUuids {
  static const missingMessage = 'UUID 待硬件方提供，见 #2 Q8';

  /// 透传服务。
  static String get service => throw UnimplementedError(missingMessage);

  /// RX：App 写入（Write Without Response）。
  static String get rx => throw UnimplementedError(missingMessage);

  /// TX：设备通知（Notify）。
  static String get tx => throw UnimplementedError(missingMessage);
}

/// 一组透传 UUID。正式代码用 [BleServiceIds.transparent]，测试里随便给。
class BleServiceIds {
  const BleServiceIds({required this.service, required this.rx, required this.tx});

  /// 读 [BleUuids]；UUID 没到之前会抛 [UnimplementedError]。
  factory BleServiceIds.transparent() =>
      BleServiceIds(service: BleUuids.service, rx: BleUuids.rx, tx: BleUuids.tx);

  final String service;
  final String rx;
  final String tx;
}

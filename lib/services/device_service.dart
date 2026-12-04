import '../models/device.dart';
import '../models/device_state.dart';
import '../models/output_mode.dart';

/// 设备离线时调用控制方法抛出。
class DeviceOfflineException implements Exception {
  const DeviceOfflineException([this.deviceId]);

  final String? deviceId;

  @override
  String toString() => 'DeviceOfflineException(${deviceId ?? '-'})';
}

/// 设备通信的抽象。ViewModel 和 View 只能依赖这个类。
///
/// 现在由 MockDeviceService 实现，以后换成基于 flutter_blue_plus 的 BLE 实现。
/// 约定：set 类方法只负责"下发指令"，真正的状态以 [stateStream] 推送为准。
abstract class DeviceService {
  /// 当前已知的全部设备（快照）。
  List<Device> get devices;

  /// 当前选中的设备；离线时仍返回最近使用的那台。
  Device? get currentDevice;

  /// 当前设备的状态（快照）。
  DeviceState get state;

  /// 设备列表变化（上线、下线、重命名等）。
  Stream<List<Device>> get devicesStream;

  /// 当前设备变化（切换设备，或当前设备的在线状态、本地名称变化）。
  Stream<Device?> get currentDeviceStream;

  /// 当前设备回传的状态。
  Stream<DeviceState> get stateStream;

  Future<void> selectDevice(String deviceId);

  /// 设置输出模式：增益 L / M / H 或 LO 输出（协议 SET_GAIN）。不改变音量。
  /// 当前设备离线时抛出 [DeviceOfflineException]。
  Future<void> setOutputMode(OutputMode mode);

  /// [volume] 是界面音量 0–100，由 Service 换算成硬件音量 0–64 下发。
  /// 当前设备离线时抛出 [DeviceOfflineException]。
  Future<void> setVolume(int volume);

  /// 当前设备离线时抛出 [DeviceOfflineException]。
  Future<void> setMuted(bool muted);

  /// 设置设备的本地名称（PRD D-10），只保存在本机；离线设备也可以改。
  /// [localName] 为 null 或空白时清除本地名称，恢复显示蓝牙名称。
  Future<void> renameDevice(String deviceId, String? localName);

  void dispose();
}

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/output_mode.dart';
import '../models/work_mode.dart';

/// 设备离线时调用控制方法抛出。
class DeviceOfflineException implements Exception {
  const DeviceOfflineException([this.deviceId]);

  final String? deviceId;

  @override
  String toString() => 'DeviceOfflineException(${deviceId ?? '-'})';
}

/// 指令发出后设备没有执行成功（PRD C-06）：2 秒内没有应答，或设备回了失败的状态码。
///
/// 抛出之前 Service 已经通过 [DeviceService.stateStream] 把设备当前的值重新推了一遍，
/// 界面据此恢复，再提示“设置失败，请重试”。
class DeviceCommandException implements Exception {
  const DeviceCommandException([this.reason]);

  /// 给日志看的原因，不显示给用户。
  final String? reason;

  @override
  String toString() => 'DeviceCommandException(${reason ?? '-'})';
}

/// 手机蓝牙能不能用。只影响“找不到设备”时界面上的提示文字。
enum BluetoothStatus {
  /// 可以用（或还不知道）。
  ready,

  /// 蓝牙关着。
  off,

  /// 用户没给蓝牙权限（Android 12+ 是“附近的设备”）。
  unauthorized,

  /// 这台手机不支持 BLE。
  unsupported,
}

/// 设备通信的抽象。ViewModel 和 View 只能依赖这个类。
///
/// 正式实现是 `BleDeviceService`（BLE + 控制协议）；`MockDeviceService` 给界面测试用。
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

  /// 当前设备变化（切换设备，或当前设备的在线状态、本地名称、固件问题变化）。
  Stream<Device?> get currentDeviceStream;

  /// 当前设备回传的状态。
  Stream<DeviceState> get stateStream;

  /// 手机蓝牙的状态（快照）。
  BluetoothStatus get bluetoothStatus;

  Stream<BluetoothStatus> get bluetoothStatusStream;

  /// 重新找一遍设备（D-01）：App 启动、回到前台、打开设备列表时调用。
  /// 先找系统已连接的，找不到再后台扫描（#74）。已经在找时直接等那一次结束。
  Future<void> refresh();

  /// App 退到后台：停止扫描和定时查找，已有的连接保留。再调 [refresh] 恢复。
  void suspend();

  /// 切换当前设备（D-05）。设备在线时重新读一次状态（C-01）。
  Future<void> selectDevice(String deviceId);

  /// 转动增益旋钮到 [mode]（PRD C-02）。不改变音量。按协议 v0.4 第 8 节发指令：
  /// - 转到 L / M / H：当前是 LO 模式时先发 SET_LO_MODE(00)，成功后再发 SET_GAIN；否则直接发 SET_GAIN
  /// - 转到 LO：发 SET_LO_MODE(01)
  ///
  /// 几个 set 方法共同的约定：当前设备离线（或需要升级固件）时抛 [DeviceOfflineException]；
  /// 设备没有执行成功时抛 [DeviceCommandException]（C-06）。
  Future<void> setOutputMode(OutputMode mode);

  /// 切换 LO 模式（协议 SET_LO_MODE）：true 切到 LO，false 回到增益模式。不改变增益档位和音量。
  Future<void> setLoMode(bool lineOut);

  /// [volume] 是界面音量 0–100，由 Service 换算成硬件音量 0–64 下发。
  Future<void> setVolume(int volume);

  Future<void> setMuted(bool muted);

  /// 切换工作模式 USB / 蓝牙（协议 SET_WORK_MODE，PRD C-08）。不改变其他状态。
  Future<void> setWorkMode(WorkMode mode);

  /// 设置设备的本地名称（PRD D-10），只保存在本机；离线设备也可以改。
  /// [localName] 为 null 或空白时清除本地名称，恢复显示蓝牙名称。
  Future<void> renameDevice(String deviceId, String? localName);

  void dispose();
}

import '../models/device.dart';
import '../models/device_state.dart';
import '../models/digital_filter.dart';
import '../models/eq_settings.dart';
import '../models/gain.dart';
import '../models/nearby_device.dart';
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

/// 用户在“添加设备”页选的设备不是我们的播放器（没有透传服务，或型号不对）。
class DeviceNotSupportedException implements Exception {
  const DeviceNotSupportedException([this.deviceId]);

  final String? deviceId;

  @override
  String toString() => 'DeviceNotSupportedException(${deviceId ?? '-'})';
}

/// 连接用户在“添加设备”页选的设备失败：连接超时、设备走远、握手中途断开等。
class DeviceConnectException implements Exception {
  const DeviceConnectException([this.reason]);

  /// 给日志看的原因，不显示给用户。
  final String? reason;

  @override
  String toString() => 'DeviceConnectException(${reason ?? '-'})';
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

  /// 自动连接的设备不是 Forms（型号不对、没有透传服务，或 GET_DEVICE_INFO 检验不通过），已经断开：
  /// 发出设备标识，界面提示“请连接 Forms”。同一台设备在成功连上之前只发一次。
  /// “添加设备”页手动选的设备不走这里，由 [addDevice] 抛 [DeviceNotSupportedException]。
  Stream<String> get notFormsDevices;

  /// 重新找一遍设备（D-01）：App 启动、回到前台、打开设备列表时调用。
  /// 后台扫描附近的设备并自动连接（#74）。已经在找时直接等那一次结束。
  Future<void> refresh();

  /// App 退到后台：停止扫描和定时查找，已有的连接保留。再调 [refresh] 恢复。
  void suspend();

  /// 切换当前设备（D-05）。设备在线时重新读一次状态（C-01）。
  Future<void> selectDevice(String deviceId);

  /// “添加设备”页：扫描附近所有在广播的 BLE 设备。
  ///
  /// 每发现一台（或信号强度变了）推一次完整列表：名称是 FORMS 的在前，其次有名称的，
  /// 同组内信号强的在前。扫描期间后台查找暂停扫描；到时间自动结束流，取消订阅也会停止扫描。
  /// 蓝牙不可用、没有权限时流里报错后结束。
  Stream<List<NearbyDevice>> scanNearby();

  /// 连接用户在“添加设备”页选的设备并握手，成功后它成为当前设备，记入“我的设备”，
  /// 以后按设备标识自动重连（不要求名称是 FORMS）。已经在线的设备直接切换过去。
  ///
  /// 不是我们的播放器时抛 [DeviceNotSupportedException]；连不上时抛 [DeviceConnectException]。
  /// 握手检验不通过（GET_DEVICE_INFO 没应答、状态码不对等）也算不是我们的播放器，抛 [DeviceNotSupportedException]。
  /// 协议版本比 App 新的设备照样加入（显示“需要更新 App”），不抛异常。
  Future<void> addDevice(String deviceId);

  /// 转动增益旋钮到 L / M / H（PRD C-02，协议 SET_GAIN）。不改变 LO 模式和音量。
  /// 旋钮只在增益模式（G）下能转，LO 模式下由界面拦住。
  ///
  /// 几个 set 方法共同的约定：当前设备离线（或需要更新 App）时抛 [DeviceOfflineException]；
  /// 设备没有执行成功时抛 [DeviceCommandException]（C-06）。
  Future<void> setGain(Gain gain);

  /// 旋钮下方的 LO 开关（PRD C-02，协议 SET_LO_MODE）：true 切到 LO，false 回到增益模式。
  /// 不改变增益档位和音量。
  Future<void> setLoMode(bool lineOut);

  /// [volume] 是界面音量 0–100，由 Service 换算成硬件音量 0–64 下发。
  ///
  /// [waitForReply] 为 false：拖动中途用，发出去就返回，不等设备应答、不检验，也不改 [state]；
  /// 松手时再用默认的 true 发最终值，以它的应答为准（硬件方 2026-12-13）。
  Future<void> setVolume(int volume, {bool waitForReply = true});

  Future<void> setMuted(bool muted);

  /// 切换工作模式 USB / 蓝牙（协议 SET_WORK_MODE，PRD C-08）。不改变其他状态。
  Future<void> setWorkMode(WorkMode mode);

  /// 设置 EQ 的一个频点（协议 SET_EQ，5.9）。不改变其他状态。
  /// 设备不支持 EQ（[DeviceState.eq] 为 null）时由界面拦住，不调用。
  Future<void> setEq(EqPoint point);

  /// 切换数字滤波器（协议 SET_FILTER，5.10）。不改变其他状态。
  Future<void> setFilter(DigitalFilter filter);

  /// 设置设备的本地名称（PRD D-10），只保存在本机；离线设备也可以改。
  /// [localName] 为 null 或空白时清除本地名称，恢复显示蓝牙名称。
  Future<void> renameDevice(String deviceId, String? localName);

  void dispose();
}

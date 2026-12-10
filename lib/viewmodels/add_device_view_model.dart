import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/nearby_device.dart';
import '../services/device_service.dart';

/// “添加设备”页的状态：扫描附近所有 BLE 设备，用户选一台后连接。
class AddDeviceViewModel extends ChangeNotifier {
  AddDeviceViewModel(this._service);

  static const notSupportedMessage = '这台设备不是 Forms 播放器，请连接 Forms';
  static const connectFailedMessage = '连接失败，请把播放器靠近手机后重试';
  static const scanFailedMessage = '搜索失败，请确认手机蓝牙已打开、并允许 App 使用蓝牙';

  final DeviceService _service;

  List<NearbyDevice> _devices = const [];
  StreamSubscription<List<NearbyDevice>>? _scan;
  bool _scanning = false;
  bool _scanFailed = false;
  String? _connectingId;
  bool _showUnnamed = false;
  bool _disposed = false;

  /// 有名称的设备：FORMS 在前，其余按信号强弱（顺序由 Service 排好）。
  List<NearbyDevice> get namedDevices => _devices.where((d) => d.hasName).toList();

  /// 没有名称的设备，默认收起。
  List<NearbyDevice> get unnamedDevices => _devices.where((d) => !d.hasName).toList();

  bool get isScanning => _scanning;

  /// 上一次搜索失败（蓝牙没开、没有权限等）。
  bool get scanFailed => _scanFailed;

  /// 正在连接的设备；连接期间别的设备不能点。
  String? get connectingId => _connectingId;

  bool get isConnecting => _connectingId != null;

  bool get showUnnamed => _showUnnamed;

  void toggleUnnamed() {
    _showUnnamed = !_showUnnamed;
    notifyListeners();
  }

  /// 开始（或重新开始）搜索。
  void scan() {
    if (isConnecting) return;
    _scan?.cancel();
    _devices = const [];
    _scanning = true;
    _scanFailed = false;
    _scan = _service.scanNearby().listen(
      (devices) {
        _devices = devices;
        _notify();
      },
      onError: (Object e) {
        debugPrint('搜索附近设备失败：$e');
        _scanFailed = true;
        _notify();
      },
      onDone: () {
        _scan = null;
        _scanning = false;
        _notify();
      },
    );
    _notify();
  }

  void stopScan() {
    _scan?.cancel();
    _scan = null;
    if (_scanning) {
      _scanning = false;
      _notify();
    }
  }

  /// 连接 [device]。成功返回 null；失败返回要提示给用户的文字。
  Future<String?> add(NearbyDevice device) async {
    if (isConnecting) return null;
    // 先停止搜索再连接：Android 上边扫描边连接容易失败。
    stopScan();
    _connectingId = device.id;
    _notify();
    try {
      await _service.addDevice(device.id);
      return null;
    } on DeviceNotSupportedException {
      return notSupportedMessage;
    } on DeviceConnectException {
      return connectFailedMessage;
    } catch (e, st) {
      debugPrint('添加设备 ${device.id} 失败：$e\n$st');
      return connectFailedMessage;
    } finally {
      _connectingId = null;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _scan?.cancel();
    super.dispose();
  }
}

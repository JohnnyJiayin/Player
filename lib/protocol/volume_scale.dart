import 'protocol_constants.dart';

/// App 端的音量换算（协议 v0.4 第 5.6 节“App 端换算”）。所有换算只在这里做。
///
/// - 界面 0–100，硬件 0–[Protocol.maxVolume]（64），设备按键每次跳 4。
/// - 发给设备：界面值 × 0.64 向下取整，`(ui * 64) ~/ 100`。
/// - 设备回传（GET_STATE、SET_VOLUME 应答、NOTIFY_STATE）：硬件值 ÷ 0.64 向上取整，
///   `(device * 100 + 63) ~/ 64`。
/// - 只用整数运算，不用浮点。
///
/// 例：界面 2 → 1，78 → 49，100 → 64；设备 1 → 2，50 → 79，64 → 100。
/// 对任意硬件值 d，`uiToDevice(deviceToUi(d)) == d`。

/// 界面音量最大值。
const uiVolumeMax = 100;

/// 界面音量 0–100 → 下发给设备的硬件音量 0–64（向下取整）。超出范围的输入先夹到 0–100。
int uiToDevice(int ui) => (ui.clamp(0, uiVolumeMax) * Protocol.maxVolume) ~/ uiVolumeMax;

/// 设备回传的硬件音量 0–64 → 界面音量 0–100（向上取整）。超出范围的输入先夹到 0–64。
int deviceToUi(int device) =>
    (device.clamp(0, Protocol.maxVolume) * uiVolumeMax + Protocol.maxVolume - 1) ~/
    Protocol.maxVolume;

/// 设备回传 [device] 后界面应显示的音量：[currentUi] 换算后和 [device] 相同时保留用户当前的界面值
/// （例如用户调到 78，设备回 49，界面仍是 78，不会跳成 77）；否则显示 `deviceToUi(device)`。
int uiForDeviceVolume(int device, {required int currentUi}) =>
    uiToDevice(currentUi) == device ? currentUi.clamp(0, uiVolumeMax) : deviceToUi(device);

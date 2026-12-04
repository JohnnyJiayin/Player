# 蓝牙播放器遥控（UI + Mock）

Flutter 实现的蓝牙播放器遥控 App 界面，支持 iOS 13+ / Android 8.0+。
蓝牙和网络部分全部是 Mock，状态管理用 provider（ChangeNotifier）。

## 运行

仓库里只有 Dart 代码，iOS / Android 平台工程由 Flutter 生成：

```sh
./tool/setup.sh          # 生成 ios/、android/，设置最低版本，pub get
flutter run              # 选择 iOS 模拟器或 Android 模拟器
flutter test
```

需要 Flutter 3.35 及以上。包名默认 `com.example.bt_remote`，可用 `ORG=com.yourco ./tool/setup.sh` 修改。

## 目录

```
lib/
  main.dart                 组合根：唯一创建 Mock 实现的地方
  app.dart                  Provider 注入 + MaterialApp（固定深色）
  models/                   Device、OutputMode、DeviceState、ChatMessage
  services/                 DeviceService / ChatService 抽象类 + Mock 实现
  protocol/                 BLE 控制协议 v0.3 的 App 端实现（纯 Dart，不依赖 BLE 库）
  ble/                      BLE 基础层：flutter_blue_plus 封装、透传通道（还没接进 main.dart）
  viewmodels/               DeviceViewModel、ChatViewModel（只依赖抽象类）
  views/                    控制主页、设备列表弹层、客服聊天页
  widgets/                  GainKnob（独立可复用）及其他控件
  theme/app_theme.dart      黑金配色和 ThemeData，所有颜色从这里取
```

## Mock 行为

- 设备：2 台在线（FORMS、便携播放器）、1 台离线（书房播放器），用 MAC 地址形式的系统设备标识区分（设备没有序列号）。在设备列表里选离线设备即可看到离线状态。设备没有电量检测，界面不显示电量。
- 输出模式：旋钮四档 L / M / H / LO。增益和音量互相独立，切换输出模式不改变音量。
- 音量：界面 0–100，硬件 0–64（设备按键每次跳 4），只在 `protocol/volume_scale.dart` 里换算（整数运算）：发给设备 `uiToDevice` = `(ui * 64) ~/ 100`（向下取整）；设备回传 `deviceToUi` = `(device * 100 + 63) ~/ 64`（向上取整）。设备回传值和界面当前值换算结果相同时保留界面的值（调到 78 → 发 49 → 仍显示 78）；否则显示 `deviceToUi`（设备按键调到 53 → 显示 83）。拖动时只在换算后的硬件音量变化时下发，每 100ms 最多一次，松手再发一次最终值。Mock 设备初始硬件音量 32（界面 50）。
- set 调用 100ms 后通过 Stream 回传新状态，界面只显示回传的值。
- 聊天：预置 4 条历史消息（其中 1 条未读，主页显示红点）。发送约 600ms 后得到结果，20% 概率失败（红色感叹号，点击重发）；成功的消息发出 1 秒后客服自动回复。

## 换成真实 BLE

实现 `DeviceService`（例如基于 flutter_blue_plus），然后在 `main.dart` 里把 `MockDeviceService.new` 换掉，ViewModel 和 View 不用改。

## 控制协议（protocol/）

对应《播放器遥控 BLE 控制协议 v0.3（草案）》，章节号在代码注释里标出。

| 文件 | 内容 |
| --- | --- |
| `protocol_constants.dart` | 帧头、指令码、状态码、型号、超时、透传 UUID（`FFE0` / `FFE2` / `FFE1`）、蓝牙名称 `FORMS` 等常量 |
| `crc8.dart` / `frame.dart` | CRC-8/SMBUS、帧编解码、字节流切帧（`FrameDecoder`） |
| `messages.dart` | 各指令数据部分 ↔ `OutputMode` / `DeviceStatus`（输出模式、音量 0–64、静音）等模型 |
| `protocol_transport.dart` | 透传通道抽象：BLE 实现写 RX、听 TX Notify |
| `volume_scale.dart` | 界面 0–100 ↔ 硬件 0–64 的换算（`uiToDevice` / `deviceToUi` / `uiForDeviceVolume`），App 里唯一做换算的地方 |
| `protocol_client.dart` | 序号分配、按序号匹配应答、2 秒超时、03/04 自动重发、主动上报、第 8 节握手 |
| `simulated_dsp.dart` | 按协议应答的模拟设备：增益和音量互相独立，音量 0–64（初始 32，按键 ±4），没有电量和序列号（2026-12-04 硬件方答复）；能模拟旧固件、指令超时、断开重连 |

`test/protocol/frame_test.dart` 把协议文档里的全部示例帧当作测试向量，文档改示例时要同步改这里。

还没接到 `DeviceService` 上。协议里的音量是 0–64，界面是 0–100，接入时用 `volume_scale.dart` 换算（`MockDeviceService` 已经按这个方式模拟）。

## 后端（server/）

账号登录和售后聊天的后端在 `server/`：Python 3.12+、FastAPI、PostgreSQL 16。启动、迁移、测试见 [server/README.md](server/README.md)，最快的方式：

```sh
cd server && docker compose up --build   # http://localhost:8000/healthz
```

CI（`.github/workflows/`）：`flutter.yml` 跑 `flutter analyze`、`flutter test` 和 Android debug 构建；`server.yml` 跑 `ruff check` 和 `pytest`（带 Postgres 服务）。

## BLE 基础层（ble/）

| 文件 | 内容 |
| --- | --- |
| `ble_uuids.dart` | `BleServiceIds`：默认取 `Protocol` 里的透传 UUID（协议 v0.2 第 2 节），测试里可以换成别的 |
| `ble_central.dart` | `BleCentral` 抽象：蓝牙状态、系统已连接设备、连接/断开事件、发现服务、Notify、Write Without Response |
| `flutter_blue_plus_central.dart` | `BleCentral` 的真实实现，整个 App 只有这个文件 import flutter_blue_plus |
| `ble_protocol_transport.dart` | `ProtocolTransport` 的 BLE 实现：连接 → 发现服务 → 先打开 TX 通知 → 之后才写 RX；断开后再写抛 `BleDisconnectedException` |

权限：Android 12+ 申请 `BLUETOOTH_CONNECT`、`BLUETOOTH_SCAN`（`neverForLocation`），Android 11 及以下用旧蓝牙权限 + 定位；iOS 用 `NSBluetoothAlwaysUsageDescription`。

flutter_blue_plus 锁定在 1.36.8：这是最后一个 BSD-3 许可的版本，2.x 起改为非营利免费、商业使用需付费的许可，并要求在代码里声明许可类型。升级前需要项目负责人确认许可。

下一步：写一个基于 `BleCentral` + `ProtocolClient` 的 `DeviceService`（先按蓝牙名称 `FORMS` 筛选，再用 GET_DEVICE_INFO 确认），在 `main.dart` 里替换 `MockDeviceService`。

## 连后端（API_BASE_URL）

登录和客服聊天默认用 Mock（任意合法手机号 + 验证码 `123456` 即可登录），不需要后端。要连真实后端：

```sh
cd server && docker compose up --build                         # 先起后端，见 server/README.md
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000    # Android 模拟器（10.0.2.2 是宿主机）
flutter run --dart-define=API_BASE_URL=http://localhost:8000   # iOS 模拟器
```

- 后端用 `SMS_PROVIDER=console` 时，验证码打在后端日志里（`docker compose logs -f api`）
- debug 包允许 http 连本机后端；正式包必须用 https（生产环境的后端只开 HTTPS / WSS）
- 登录凭证存在系统安全存储里（iOS Keychain / Android Keystore），重开 App 不用重新登录
- 设备仍然是 Mock，和 `API_BASE_URL` 无关

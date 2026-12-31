# Audirect（蓝牙播放器遥控）

Flutter 实现的蓝牙播放器遥控 App，支持 iOS 13+ / Android 8.0+，状态管理用 provider（ChangeNotifier）。

- 设备：默认走真实蓝牙（BLE 控制协议，硬件方 2026-12-17 版：帧尾 `AA 55`、EQ、滤波器）；新固件样机到位前可以用模拟设备联调（`DEVICE=sim`，见下文）
- 登录和客服聊天：默认 Mock；传 `API_BASE_URL` 后连 `server/` 里的后端

## 运行

仓库里只有 Dart 代码，iOS / Android 平台工程由 Flutter 生成：

```sh
./tool/setup.sh          # 生成 ios/、android/，设置最低版本，pub get
flutter run                               # 真实蓝牙：要真机 + 新固件的播放器
flutter run --dart-define=DEVICE=sim      # 模拟设备：模拟器上就能跑通设备识别和控制
flutter run --dart-define=NO_ACK=true     # 临时：样机固件还不回应答时联调（不握手、设置指令不等应答）
flutter test
```

`NO_ACK` 只在固件加上应答之前用：名称是 FORMS 的设备连上就能控制，指令只发不等应答，界面按操作的值显示，不读设备的实际状态。不传就是正常的应答流程。

打 Android 包：

```sh
flutter build apk --release                                              # 正式版：包名 com.example.bt_remote，名字 Audirect
flutter build apk --release --dart-define=TEST_APP=true --dart-define=NO_ACK=true   # 测试版：包名 com.example.bt_remote.test，名字“Audirect 测试”
```

`TEST_APP=true` 只换包名和桌面上的名字（在 `android/app/build.gradle.kts` 里读），所以测试版和正式版能同时装在一台手机上，登录状态、设备记录各存各的。两个包都输出到 `build/app/outputs/flutter-apk/app-release.apk`，打完一个先拷走再打另一个。

需要 Flutter 3.38 及以上（file_picker 的要求）。包名默认 `com.example.bt_remote`，可用 `ORG=com.yourco ./tool/setup.sh` 修改。

## 目录

```
lib/
  main.dart                 组合根：唯一知道具体实现的地方（按 DEVICE、API_BASE_URL 选实现）
  app.dart                  Provider 注入 + MaterialApp（固定深色）；回到前台时重新找设备
  models/                   Device、OutputMode、DeviceState、ChatMessage、ConversationSummary
  services/                 DeviceService / ChatService / AuthService 抽象类
                            + BleDeviceService（真实设备）、api/（连后端）、Mock 实现
  protocol/                 BLE 控制协议的 App 端实现（纯 Dart，不依赖 BLE 库）
  ble/                      BLE 基础层：flutter_blue_plus 封装、透传通道、模拟的手机蓝牙
  viewmodels/               DeviceViewModel、AddDeviceViewModel、ChatViewModel、AdminInboxViewModel、AuthViewModel（只依赖抽象类）
  views/                    控制主页、设备列表弹层、添加设备页、登录页、聊天页、管理员会话列表、注销确认页、
                            模拟器面板
  widgets/                  GainKnob（独立可复用）及其他控件
  theme/app_theme.dart      黑金配色和 ThemeData，所有颜色从这里取
```

## 设备识别与控制（BleDeviceService）

`services/ble_device_service.dart` 把 `BleCentral`（手机蓝牙）和 `ProtocolClient`（控制协议）接成 `DeviceService`，ViewModel 和 View 不知道底下是真机还是模拟设备。

- **找设备（D-01、#74）**：App 自己扫描 BLE 并连接，用户不用去系统设置里操作。播放器在系统蓝牙设置里连的是传统蓝牙（音频），控制用的 BLE 透传系统不会替我们连。每轮先查系统里已经连着的 BLE 设备（快速通道，比如 App 之前连上还没断开的），再按名称 `FORMS` 后台扫描 BLE 广播（10 秒一轮）：当前设备不在线时每轮都扫，在线时只在启动、回到前台、打开设备列表时扫一轮，找附近别的设备。找到后连接并握手（GET_DEVICE_INFO → GET_STATE），握手成功才算“我们的设备”；名称不是 `FORMS` 的设备不会自动连。App 在前台时每 2 秒重试，退到后台停止
- **添加设备**：设备列表弹层右上角、没有设备时的空状态里有“添加设备”，打开后列出附近所有在广播的 BLE 设备（名称、设备标识、信号强度），名称是 `FORMS` 的标为“播放器”排在最前，其次有名称的按信号强弱，没有名称的默认收起。用户点一台就连接并握手：成功后回到主页、它成为当前设备；没有透传服务或型号不对时提示“这台设备不是 FORMS 播放器”；连不上时提示靠近重试。加过的设备记在本机，以后按设备标识自动重连，名称不是 `FORMS` 也可以（比如模块的 BLE 广播名和传统蓝牙名不一样）。这个页面扫描期间后台查找暂停扫描
- **连接状态（D-02）**：断开后 1 秒内界面变离线，控件不可用；设备回来后自动重连并重新读取状态
- **上次使用的设备（D-04）、多设备切换（D-05）**：历史设备和本地名称存在本机；启动时当前设备是上次用的那台。切换设备时重新读一次状态
- **不是 Forms 的设备**：型号不对、没有透传服务，或 GET_DEVICE_INFO 检验不通过（没应答、回“协议版本不支持”、应答不对）的设备，App 断开蓝牙，主页提示“连接的设备不是 Forms 播放器，已断开。请连接 Forms”（每台只提示一次，连上过之后再不通过会再提示）；检验不通过的稍后重试。不提示升级固件（2026-12-10 硬件方）。“添加设备”页手动选的提示“这台设备不是 Forms 播放器，请连接 Forms”。协议版本比 App 新时提示“需要更新 App”
- **控制（C-01 ~ C-04、C-07）**：输出模式四档 L / M / H / LO、音量、静音都以设备应答和主动上报为准；设备上按键改了状态，界面跟着变
- **滤波器（协议 5.10）**：点主页标题“滤波器”，从屏幕底部弹出 1–6 六档（对应协议 `00`–`05`），每档写明滤波器名称（芯片手册里的英文名，如 Sharp Roll-off filter），选了不自动关，方便来回对比；以设备应答为准
- **失败处理（C-06）**：2 秒没应答或设备拒绝时提示“设置失败，请重试”，界面回到设备的真实状态；设备忙时自动重发一次
- **蓝牙没开 / 没有权限**：空状态里提示打开蓝牙或去系统设置授权

音量：界面 0–100，硬件 0–64（设备按键每次跳 4），只在 `protocol/volume_scale.dart` 里换算（整数运算）：发给设备 `uiToDevice` = `(ui * 64) ~/ 100`（向下取整）；设备回传 `deviceToUi` = `(device * 100 + 63) ~/ 64`（向上取整）。设备回传值和界面当前值换算结果相同时保留界面的值（调到 78 → 发 49 → 仍显示 78）；否则显示 `deviceToUi`（设备按键调到 53 → 显示 83）。拖动时只在换算后的硬件音量变化时下发，每 100ms 最多一次；松手时最终值和最近一次下发的（没下发过就和设备当前的）不同才再发一次，所以音量已经是 100 或 0 时继续往外拖不会重复下发。

### 模拟设备（DEVICE=sim）

新固件的样机到位之前，用模拟的手机蓝牙（`ble/simulated_ble_central.dart`）+ 按协议应答的模拟设备（`protocol/simulated_dsp.dart`）联调。整套 App 走的是和真机相同的代码（`BleDeviceService` → `BleProtocolTransport` → `ProtocolClient`），只有最底下的 `BleCentral` 是模拟的。

```sh
flutter run --dart-define=DEVICE=sim
```

预置的设备和真机一样都靠 App 扫描发现：两台新固件的 FORMS、一台旧固件的 FORMS（不应答，App 连上后断开，提示请连接 Forms）、一台关着机的 FORMS（在模拟器面板里开机后扫描到并连上）、一台同样用 `FFE0` 的别家设备 BT05（不会自动连；在“添加设备”里选它会提示不是 FORMS 播放器），另有一个手环和一台没名称的设备，只出现在“添加设备”的列表里。

主页标题显示“滤波器 · 模拟”（点标题和真机模式一样打开滤波器面板），**长按标题**打开模拟器面板：可以让设备关机 / 开机、按设备上的音量和静音键、让下一条指令不应答（看失败提示）。模拟设备的历史和本地名称单独存，不和真机的混在一起。

真机联调要等新固件样机（#69），目前真实蓝牙这条路径只有单元测试和模拟设备验证过。

## Mock 行为（登录和聊天，不传 API_BASE_URL 时）

- 登录：任意合法手机号 + 验证码 `123456`。手机号 `13900000000` 登录是**管理员**，其他号码是普通用户
- 普通用户的聊天：预置 4 条历史消息（其中 1 条未读，主页显示红点）。发送约 600ms 后得到结果，20% 概率失败（红色感叹号，点击重发）；成功的消息发出 1 秒后客服自动回复
- 图片 / 文件：不真的上传，用 1 秒模拟上传进度，之后和文字消息一样（也有 20% 概率失败）
- 管理员：进入的是会话列表，预置 3 个用户的会话（两个有未读角标）；点进去可以看历史并回复，1 秒后模拟用户回一句
- `MockDeviceService`（2 台在线、1 台离线的假设备）只在测试里用，`main.dart` 不再使用

## 账号与客服

- 遥控不需要登录；第一次点右上角“联系客服”时才要求登录（L-01）
- 登录后按角色进入不同界面（L-08）：普通用户进自己和客服的会话；管理员进会话列表（M-01），按最新消息时间排序，显示用户名、最后一条消息、时间和未读角标（M-03），点进去回复（M-02）。主页右上角的红点：普通用户是自己会话的未读，管理员是所有会话未读之和
- 聊天页（管理员是会话列表）右上角菜单：**退出登录**（L-06），退出后回到控制主页；**注销账号**（L-07），进入注销确认页，说明后果并二次确认后删除账号、会话和消息，不可恢复。管理员账号由后台创建，App 里不能注销
- 图片和文件（U-05）：输入框左边的“+”可以选**相册**、**拍照**、**文件**，选好直接发送，用户和客服都能发。图片压缩到长边 2048 像素（JPEG 质量 85），在气泡里按原比例显示，点开看大图（可缩放）；JPEG / PNG / GIF / WebP 以外的图片（比如 HEIC）当文件发。文件显示文件名和大小，点一下下载并用手机上能打开它的应用打开。单个不超过 20MB（超过的选完直接提示，不发送）。发送中显示上传进度，失败点击重发（已经传完的不再传）。别人发的附件第一次显示 / 打开时下载，缓存在本机，退出登录时清掉。权限：iOS 的相册、相机说明在 `ios/Runner/Info.plist`
- 聊天可靠性（N-04）：发不出去的消息标为失败、留在列表里，点击重发（同一个 `client_msg_id`，不会重复）；WebSocket 断开后按 1、2、4…30 秒退避重连，心跳没有回应也当作断开；连上后补拉断开期间的消息

## 控制协议（protocol/）

对应《播放器遥控 BLE 控制协议 v0.1（草案）》硬件方 2026-12-17 版，章节号在代码注释里标出。
最近两版的改动（SET_FILTER、状态 9 字节；帧尾 `AA 55`、SET_EQ、应答序号填 00）和待硬件确认的问题见 `docs/protocol-eq.md`。

EQ 界面先隐藏（硬件 DSP 还在开发）：`flutter run --dart-define=EQ=true` 可以打开，见 `lib/feature_flags.dart`。

| 文件 | 内容 |
| --- | --- |
| `protocol_constants.dart` | 帧头、指令码、状态码、型号、超时、透传 UUID（`FFE0` / `FFE2` / `FFE1`）、蓝牙名称 `FORMS` 等常量 |
| `crc8.dart` / `frame.dart` | CRC-8/SMBUS、帧编解码、字节流切帧（`FrameDecoder`） |
| `messages.dart` | 各指令数据部分 ↔ `OutputMode` / `DeviceStatus`（输出模式、音量 0–64、静音）等模型 |
| `protocol_transport.dart` | 透传通道抽象：BLE 实现写 RX、听 TX Notify |
| `volume_scale.dart` | 界面 0–100 ↔ 硬件 0–64 的换算（`uiToDevice` / `deviceToUi` / `uiForDeviceVolume`），App 里唯一做换算的地方 |
| `protocol_client.dart` | 一次只等一条应答（设备应答序号填 00，见 `docs/protocol-eq.md`）、排队时同类请求只发最新的、2 秒超时、03/04 自动重发、主动上报、第 8 节握手 |
| `simulated_dsp.dart` | 按协议应答的模拟设备：增益 L/M/H 和 LO 模式两个字段，增益和音量互相独立，音量 0–64（初始 32，按键 ±4），工作模式 USB / 蓝牙，只报是否低电量，没有序列号和固件版本号（2026-12-04、12-06 硬件方答复），应答序号填 00（和现在的固件一样）；能模拟旧固件、指令超时、断开重连 |

`test/protocol/frame_test.dart` 把协议文档里的全部示例帧当作测试向量，文档改示例时要同步改这里。

`BleDeviceService` 通过 `ProtocolClient` 使用这一层。协议里的音量是 0–64，界面是 0–100，用 `volume_scale.dart` 换算。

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
| `ble_central.dart` | `BleCentral` 抽象：蓝牙状态、系统已连接设备、扫描附近所有 BLE 设备（带信号强度）、连接/断开事件、发现服务、Notify、Write Without Response |
| `flutter_blue_plus_central.dart` | `BleCentral` 的真实实现，整个 App 只有这个文件 import flutter_blue_plus |
| `ble_protocol_transport.dart` | `ProtocolTransport` 的 BLE 实现：连接 → 发现服务 → 先打开 TX 通知 → 之后才写 RX；断开后再写抛 `BleDisconnectedException` |
| `simulated_ble_central.dart` | 模拟的手机蓝牙（`DEVICE=sim` 和测试用）：挂若干台模拟设备，能模拟关机、开机、扫描、蓝牙关闭、没有权限 |

权限：Android 12+ 申请 `BLUETOOTH_CONNECT`、`BLUETOOTH_SCAN`（`neverForLocation`），Android 11 及以下用旧蓝牙权限 + 定位；iOS 用 `NSBluetoothAlwaysUsageDescription`。

flutter_blue_plus 锁定在 1.36.8：这是最后一个 BSD-3 许可的版本，2.x 起改为非营利免费、商业使用需付费的许可，并要求在代码里声明许可类型。升级前需要项目负责人确认许可。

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
- 管理员账号在后端用命令行创建（见 `server/README.md`），用它的手机号登录就是管理员界面
- 设备用真机还是模拟设备由 `DEVICE` 决定，和 `API_BASE_URL` 无关，两个可以一起传

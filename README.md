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
  models/                   Device、GainLevel、DeviceState、ChatMessage
  services/                 DeviceService / ChatService 抽象类 + Mock 实现
  viewmodels/               DeviceViewModel、ChatViewModel（只依赖抽象类）
  views/                    控制主页、设备列表弹层、客服聊天页
  widgets/                  GainKnob（独立可复用）及其他控件
  theme/app_theme.dart      黑金配色和 ThemeData，所有颜色从这里取
```

## Mock 行为

- 设备：2 台在线（客厅播放器、便携播放器）、1 台离线（书房播放器）。在设备列表里选离线设备即可看到离线状态。
- set 调用 100ms 后通过 Stream 回传新状态，界面只显示回传的值。
- 聊天：预置 4 条历史消息（其中 1 条未读，主页显示红点）。发送约 600ms 后得到结果，20% 概率失败（红色感叹号，点击重发）；成功的消息发出 1 秒后客服自动回复。

## 换成真实 BLE

实现 `DeviceService`（例如基于 flutter_blue_plus），然后在 `main.dart` 里把 `MockDeviceService.new` 换掉，ViewModel 和 View 不用改。

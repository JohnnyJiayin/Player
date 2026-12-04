# 推送方案评估（#73）

2026-12-04 · 草稿，结论待项目负责人确认

## 结论

**建议用阿里云移动推送（EMAS）**，备选极光推送。

- 我们的规模下不花钱：EMAS 每个应用每月 5 万台设备以内免费，超出部分 0.06 元/台，价格公开
- 要求的通道都有：iOS 走 APNs；Android 有华为、荣耀、小米、OPPO、vivo、魅族的厂商通道，App 被杀掉后靠厂商通道送达
- 后端、短信（#67）、部署（#66）已经都在阿里云，账号、权限（RAM）、账单在一处；隐私政策里的第三方也少一家
- 服务端接口支持按账号推送，正好对应 L-09（登录绑定、退出解绑）

主要风险在 Flutter 插件：pub.dev 上的两个插件都不是阿里云认证发布者发布的（见下表），接入前要先确认用哪一个。插件只是原生 SDK 的一层封装，真出问题可以自己写这层封装，不影响选型。

这份评估只查了公开文档和 pub.dev，**没有实际接入和测量到达率**。标了“未核实”的地方是按以往经验写的，接入前要到对应平台确认。

## 三个方案对比

| | 阿里云移动推送（EMAS） | 极光推送 | 个推 |
| --- | --- | --- | --- |
| iOS | APNs | APNs | APNs |
| Android 厂商通道 | 华为、荣耀、小米、OPPO、vivo、魅族、FCM | 华为、小米、OPPO、vivo、魅族等；官网的列表里没写荣耀 | 华为、荣耀、小米、OPPO、vivo、魅族 |
| 费用 | 每个应用每月 5 万台以内免费；超出 0.06 元/台；资源包 1 万台 498 元起。按月去重设备数计费，不按推送条数 | 有永久免费版；高级版价格不公开，要咨询销售 | 有免费版，推送条数不限；VIP / SVIP 价格不公开，要咨询销售 |
| 免费版的限制 | 没有单独的免费版，只有免费额度 | 离线消息每天最多存 5 条、最长 3 天；下发策略只有“仅极光通道”和“极光离线再走厂商”两种；部分厂商功能标为增值服务 | 离线消息最长存 3 天；“每条消息自选下发通道”的厂商推送策略是 VIP 功能 |
| Flutter 插件 | `aliyun_push` 1.2.0（7 个月前发布，未认证的上传者，README 说封装的是阿里云官方 SDK）；`aliyun_push_flutter` 2.0.0（2 个月前发布，第三方 openmindopen.world，要求 Flutter 3.47+ 和 AGP 9） | `jpush_flutter` 3.6.4（14 天前发布，未认证的上传者，描述里写极光官方支持；下载量最大） | `getuiflut` 0.2.42（25 天前发布，认证发布者 getui.com） |
| 后端按账号推送 | 支持：`Push` 接口 `Target=ACCOUNT`，一次最多 1000 个账号 | 支持（别名），免费版一个别名最多绑 10 台设备 | 支持（别名） |
| 和现有系统的关系 | 同一个阿里云账号；请求签名和短信接口是同一套，`server/app/services/aliyun_sms.py` 里的签名函数可以直接用 | 多一个服务商、一套账号和密钥 | 同左 |

到达率：没找到三家可以横向比较的公开数据。App 被杀掉后能不能收到，取决于厂商通道本身和消息分类是否申请对，三家用的是同一批厂商通道，这一项预计差别不大（未核实）。

## 为什么不选另外两个

- **极光**：插件最活跃、用的人最多，是合适的备选。没选它是因为免费版离线消息每天只存 5 条，客服连着回几句就可能超；要放开得买高级版，价格不公开
- **个推**：免费版给得宽，插件由官方认证发布。没选它是因为它和极光一样要多接一家服务商，而它相对 EMAS 没有我们用得上的优势
- **各厂商 SDK 直接接入**：要自己对接 6 家的 SDK 和服务端接口，各家的规则变了都要自己跟，工作量明显大于用聚合服务，不考虑

## 接入前要人完成的事

1. **Apple**：正式 Bundle ID 和 APNs 密钥（#65）。EMAS 控制台要的是 `.p8` 密钥还是 `.p12` 证书，文档里没查到，配置时确认
2. **阿里云**：在 EMAS 里创建应用（iOS、Android 各一个），拿到 AppKey / AppSecret；给后端用的 RAM 子账号加移动推送权限（系统策略 `AliyunMPushFullAccess`，或者只允许 `mpush:Push`）
3. **各厂商开放平台**（都要先注册开发者账号并创建应用）：

   | 厂商 | 要拿到的参数 | 备注 |
   | --- | --- | --- |
   | 华为 | APP ID、Client Secret | 要在华为那边配置 App 签名证书的 SHA256 指纹，所以要先定好正式签名 |
   | 荣耀 | 应用参数（文档没细查） | |
   | 小米 | AppID、AppKey、AppSecret（未核实） | |
   | OPPO | AppKey、AppSecret、MasterSecret | 在“推送服务”里注册应用 |
   | vivo | AppID、AppKey、AppSecret | 还要在 EMAS 控制台配回执；vivo 手机装上 App 后默认不给通知权限，要引导用户手动打开 |
   | 魅族 | 应用参数（文档没细查） | |

   以下几点阿里云的文档没写，按以往经验很可能需要（未核实）：开发者账号要企业资质；OPPO、vivo 等要求应用先在它的应用商店上架才给正式的推送权限；各家都要申请**消息分类**，客服回复属于“即时通讯 / 私信”一类，申请对了才不受营销消息的每日条数限制。
4. **隐私政策（#68）**：把推送 SDK 和各厂商通道 SDK 写进第三方 SDK 清单，写明收集的信息（设备标识等）和用途。内容以阿里云的《移动推送 SDK 合规说明》和各厂商 SDK 的合规说明为准

## 接入方式（Sprint 3：#45、#46）

**App**

- 启动时初始化推送 SDK，申请通知权限
- 登录成功后把账号绑定到当前设备（绑定的值用后端的用户 id），退出登录和注销账号时解绑（L-09）
- 点击通知进入对应的会话（U-04）：普通用户进自己的会话，管理员进那个用户的会话

**后端**

- 新消息写库后，接收方没有在线的 WebSocket 连接时调 `Push` 接口（版本 2016-08-01），`Target=ACCOUNT`，`TargetValue` 是接收方的用户 id；用户发的消息推给所有管理员
- Android 要走厂商通道，必须带这几个参数，否则不会走：`StoreOffline=true`、`AndroidPopupActivity`、`AndroidPopupTitle`、`AndroidPopupBody`；另外按厂商带上消息分类参数（`AndroidMessageHuaweiCategory`、`AndroidMessageOppoCategory`、`AndroidMessageVivoCategory` 等）
- iOS 用 `iOSApnsEnv` 区分开发和生产环境
- 通知里只放发送方名称和消息摘要；推送失败只记日志，不影响消息本身的发送

**先做的验证**：用一台 iPhone 和一台国产 Android 手机跑通“App 被杀掉 → 客服回复 → 收到通知 → 点击进入会话”，再决定用哪个 Flutter 插件、要不要自己封装。

## 资料来源

- 阿里云移动推送计费：<https://help.aliyun.com/zh/document_detail/434638.html>、<https://help.aliyun.com/zh/document_detail/436875.html>
- 阿里云厂商通道：<https://help.aliyun.com/zh/document_detail/434677.html>、华为 <https://help.aliyun.com/zh/document_detail/434678.html>、vivo <https://help.aliyun.com/zh/document_detail/434679.html>、OPPO <https://help.aliyun.com/zh/document_detail/434680.html>、辅助弹窗 <https://help.aliyun.com/zh/document_detail/434684.html>
- 阿里云 Push 接口：<https://help.aliyun.com/zh/document_detail/2249916.html>；RAM 授权：<https://help.aliyun.com/zh/document_detail/2864453.html>
- 阿里云 EMAS 隐私政策入口：<https://help.aliyun.com/zh/document_detail/434803.html>
- 极光推送：<https://www.jiguang.cn/push>；个推：<https://www.getui.com/push>
- Flutter 插件：<https://pub.dev/packages/aliyun_push>、<https://pub.dev/packages/aliyun_push_flutter>、<https://pub.dev/packages/jpush_flutter>、<https://pub.dev/packages/getuiflut>

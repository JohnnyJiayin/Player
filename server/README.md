# Player 后端

播放器遥控 App 的后端：账号登录、售后聊天。Python 3.12+、FastAPI、PostgreSQL 16（SQLAlchemy 2.0 async + Alembic）。

## 本地运行

```sh
cd server
cp .env.example .env            # 按需修改；.env 不要提交
docker compose up --build       # 起 Postgres + API，API 启动前自动跑迁移
curl http://localhost:8000/healthz   # {"status":"ok"}
```

本机 5432 端口被占用时：`DB_PORT=55432 docker compose up --build`。

不用 Docker 跑 API（只用 Docker 起数据库）：

```sh
docker compose up -d db
python3.12 -m venv .venv && source .venv/bin/activate
pip install -e '.[dev]'
alembic upgrade head
uvicorn app.main:app --reload
```

## 迁移

```sh
alembic upgrade head                              # 升到最新
alembic revision --autogenerate -m "说明"          # 改了 app/models 之后生成迁移，生成后人工检查
```

## 测试与代码检查

测试连 Docker 里的 Postgres（不用 SQLite 代替），会自动建 `player_test` 库，每次测试前重建表。

```sh
docker compose up -d db
ruff check .
pytest                                            # 默认连 localhost:5432
TEST_DATABASE_URL=postgresql+asyncpg://player:player@localhost:55432/player_test pytest   # 改过 DB_PORT 时
```

## 配置

全部走环境变量（见 `.env.example`）：

| 变量 | 说明 |
| --- | --- |
| `DATABASE_URL` | `postgresql+asyncpg://...` |
| `JWT_SECRET` | 访问令牌签名密钥；生产环境至少 32 位，不能用默认值 |
| `ENV` | `development` / `test` / `production` |
| `SMS_PROVIDER` | 短信发送方式：`console` 只把验证码打到日志，生产环境禁止；`aliyun` 用阿里云短信服务 |
| `ALIYUN_ACCESS_KEY_ID`、`ALIYUN_ACCESS_KEY_SECRET` | `SMS_PROVIDER=aliyun` 时必填：只有短信发送权限的 RAM 子账号的 AccessKey |
| `ALIYUN_SMS_SIGN_NAME`、`ALIYUN_SMS_TEMPLATE_CODE` | `SMS_PROVIDER=aliyun` 时必填：审核通过的短信签名名称、验证码模板编号（`SMS_` 开头） |
| `APPLE_BUNDLE_ID` | Apple 登录校验 `aud` 用的 Bundle ID |
| `STORAGE_DIR` | 聊天图片和文件的存放目录，默认 `data/uploads`；Docker 里是 `/srv/data/uploads`（`uploads` 卷） |
| `ATTACHMENT_MAX_BYTES` | 单个图片 / 文件的大小上限，默认 20MB |

## 生产环境：必须走 HTTPS / WSS

代码里不处理证书。部署时必须在前面放反向代理（Nginx、Caddy、云负载均衡等）终止 TLS，对外只开放 HTTPS 和 WSS（PRD N-05）。

- 代理要转发 WebSocket 升级请求（`/api/v1/ws`），读超时大于 60 秒
- 容器里 uvicorn 带 `--proxy-headers`；按 IP 限流依赖真实客户端 IP，要把代理地址加进 `FORWARDED_ALLOW_IPS`
- 部署位置还没定（#3 Q15），目前只提供 `Dockerfile` 和 `docker-compose.yml`

## 管理员账号

管理员不能自己注册，用命令行创建（同一手机号再执行一次不会重复创建）：

```sh
python -m app.cli create-admin --phone 13800000000 --name 客服
docker compose exec api python -m app.cli create-admin --phone 13800000000 --name 客服   # 用 Docker 时
```

创建后用这个手机号走短信验证码登录即可。已经注册成普通用户的手机号不能直接改成管理员。

## 短信验证码

开发环境用 `SMS_PROVIDER=console`：验证码不发短信，打在 API 日志里（`docker compose logs -f api` 里找“验证码”）。`ENV=production` 时不允许 console，配置校验直接报错。

### 阿里云短信（SMS_PROVIDER=aliyun）

代码在 `app/services/aliyun_sms.py`，直接调阿里云 `SendSms` 接口（不依赖阿里云 SDK）。上线前要人在阿里云控制台完成（#67）：

1. 申请**短信签名**（需要企业资质），审核通过后把签名名称填到 `ALIYUN_SMS_SIGN_NAME`
2. 申请**验证码模板**，模板里只放一个变量，变量名必须是 `code`，例如“您的验证码是 ${code}，5 分钟内有效。”；模板编号填到 `ALIYUN_SMS_TEMPLATE_CODE`
3. 创建一个 RAM 子账号，只授予短信发送权限（`AliyunDysmsFullAccess`，或者只允许 `dysms:SendSms` 的自定义策略），用它的 AccessKey，不要用主账号的
4. 在部署环境里设置上面四个变量和 `SMS_PROVIDER=aliyun`。AccessKey 只放在服务器的环境变量 / `.env` 里，不要提交到仓库

发送失败时接口返回统一的错误格式，App 直接显示 `message`：

| 阿里云返回 | 接口返回 |
| --- | --- |
| `isv.BUSINESS_LIMIT_CONTROL`（触发阿里云对单个号码的流控） | 429 `sms_rate_limited`，`retry_after` 60 |
| `isv.MOBILE_NUMBER_ILLEGAL`（号码无效） | 400 `invalid_phone` |
| 其他（余额不足 `isv.AMOUNT_NOT_ENOUGH`、签名或模板没过审、AccessKey 没权限、网络不通等） | 503 `sms_unavailable`；具体原因在 API 日志里搜“阿里云短信发送失败” |

没发出去的验证码不计入“60 秒一次、每天 10 次”的限制，用户可以马上重试。日志里只有阿里云的错误码和打码的手机号，没有验证码和 AccessKey。

阿里云自己对单个号码也有流控（默认 1 条/分钟、5 条/小时、10 条/天），比我们的限制更严的部分以它为准。

这部分只用假的阿里云做过单元测试（请求参数、签名算法用阿里云文档的示例校验过、各种错误的处理），**还没有用真实的 AccessKey 发过短信**；拿到签名和模板后要用真实手机号验证一次。

## 接口

接口约定以 [wiki: Sprint 1 第 6 节](https://github.com/JohnnyJiayin/Player/wiki/Sprint-1) 为准，前缀 `/api/v1`，开发时可以看 `http://localhost:8000/docs`。

- 账号：`/auth/sms/send`、`/auth/sms/login`、`/auth/apple/login`、`/auth/refresh`、`/auth/logout`、`/me`（GET 当前账号；DELETE 注销账号，L-07）
- 聊天：`/conversations/mine`、`/conversations/{id}/messages`（GET 翻页、POST 发送）、`/conversations/{id}/read`、
  `/conversations/{id}/attachments`（上传图片 / 文件）、`/attachments/{id}`（下载）
- 管理员：`GET /conversations`（会话列表，M-01）、`GET /conversations/{id}`（列表里的一行）；普通用户调用返回 403
- 实时推送：`/api/v1/ws?token=<访问令牌>`，推送 `message.created`、`unread.updated`、`conversation.deleted`（只发给管理员）；令牌无效时关闭码 4401；客户端每 25 秒发 `{"type":"ping"}`，60 秒没有任何消息服务端断开（关闭码 4408）

### 管理员会话列表（Sprint 2，M-01 / M-03）

`GET /conversations?limit=50&before=<上一页最后一行的 last_message_at>`：所有发过消息的会话，按最新消息时间从新到旧；`limit` 默认 50、最大 100。

```json
{
  "conversations": [
    {
      "id": "…",
      "user": {"id": "…", "role": "user", "display_name": "用户0000", "phone_masked": "138****0000"},
      "unread_count": 2,
      "last_message_at": "2026-12-04T08:00:00Z",
      "last_message": {"id": "12", "text": "在吗", "sender_role": "user", "…": "…"}
    }
  ],
  "has_more": false
}
```

`unread_count` 是管理员这一侧的未读数（所有管理员共用一份已读状态，Q14）。还没发过消息的会话不在列表里。

### 图片和文件（U-05）

两步：先上传，再发一条引用它的消息。分开是为了上传能显示进度、失败重传，发消息仍按 `client_msg_id` 去重。

1. `POST /conversations/{id}/attachments`，multipart 表单：`file`（内容）、`kind`（`image` / `file`，默认 `file`）、`width` / `height`（图片宽高，可选）。返回 201：

   ```json
   {"id": "…", "kind": "image", "filename": "IMG_0001.jpg", "content_type": "image/jpeg",
    "size": 345678, "width": 1600, "height": 1200}
   ```

   - `image` 只收 JPEG / PNG / GIF / WebP（按文件头判断，不看扩展名），否则 400 `unsupported_image`；`file` 什么都收
   - 超过 `ATTACHMENT_MAX_BYTES`（默认 20MB）返回 413 `file_too_large`；按 `Content-Length` 先判断，太大的请求体不接收
   - 文件名去掉路径，最长 255 字

2. `POST /conversations/{id}/messages`，`{"client_msg_id": "…", "attachment_id": "…"}`（不用传 `text`）。返回的消息 `type` 是 `image` / `file`，`text` 为空，`attachment` 是第 1 步返回的对象（`message.created` 推送、翻页、会话列表的 `last_message` 里都有）。附件必须是发送人自己在这个会话里上传的，否则 400 `invalid_attachment`；一个附件只能发一次，换 `client_msg_id` 再发返回 409 `attachment_in_use`。

下载：`GET /attachments/{id}`，要带访问令牌。普通用户只能下载自己会话里的（别人的返回 404），管理员都能下载。图片 `Content-Disposition: inline`，文件 `attachment`；内容不会变，`Cache-Control: private, max-age=31536000, immutable`。

存储：`app/services/storage.py` 的 `Storage` 接口，现在是 `LocalStorage`（服务器磁盘，Docker 里的 `uploads` 卷，要和数据库一起备份）。部署位置定了以后可以加阿里云 OSS 的实现，接口和 App 不用改。

还没做：上传了但一直没发出去的附件（比如上传完 App 被杀掉）不会自动清理。

### 注销账号（Sprint 2，L-07）

`DELETE /me`，成功返回 204：

- 删除账号以及它的会话、会话里双方的全部消息和图片 / 文件、所有刷新令牌，不可恢复；访问令牌立刻失效
- 这个账号在线的 WebSocket 连接全部关闭（关闭码 4401）；在线的管理员收到 `{"type": "conversation.deleted", "conversation_id": "…"}`
- 同一个手机号以后再登录会得到一个全新的账号
- 验证码发送记录不删（它是短信限流的依据，否则反复注销就能绕过限流）
- 管理员账号不能在 App 里注销：返回 403 `admin_cannot_delete`
- 还没做：Apple 登录的账号注销时调用 Apple 的令牌撤销接口（需要 #65 的 Apple 密钥）
- WebSocket 连接表在进程内存里，只支持单实例部署；要多实例时需要换成 Redis 等共享的发布订阅

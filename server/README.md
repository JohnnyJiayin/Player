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
| `SMS_PROVIDER` | 短信服务商；`console` 只把验证码打到日志，生产环境禁止 |
| `APPLE_BUNDLE_ID` | Apple 登录校验 `aud` 用的 Bundle ID |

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

## 短信验证码（开发环境）

短信服务商还没定（#3），现在只有 `SMS_PROVIDER=console`：验证码不发短信，打在 API 日志里（`docker compose logs -f api` 里找“验证码”）。`ENV=production` 时不允许 console，配置校验直接报错。

## 接口

接口约定以 [wiki: Sprint 1 第 6 节](https://github.com/JohnnyJiayin/Player/wiki/Sprint-1) 为准，前缀 `/api/v1`，开发时可以看 `http://localhost:8000/docs`。

- 账号：`/auth/sms/send`、`/auth/sms/login`、`/auth/apple/login`、`/auth/refresh`、`/auth/logout`、`/me`
- 聊天：`/conversations/mine`、`/conversations/{id}/messages`（GET 翻页、POST 发送）、`/conversations/{id}/read`
- 实时推送：`/api/v1/ws?token=<访问令牌>`，推送 `message.created`、`unread.updated`；令牌无效时关闭码 4401；客户端每 25 秒发 `{"type":"ping"}`，60 秒没有任何消息服务端断开（关闭码 4408）
- WebSocket 连接表在进程内存里，只支持单实例部署；要多实例时需要换成 Redis 等共享的发布订阅

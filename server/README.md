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

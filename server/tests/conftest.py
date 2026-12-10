"""测试连 docker 里的 Postgres（不用 SQLite 代替）。

默认库：postgresql+asyncpg://player:player@localhost:5432/player_test，
可用环境变量 TEST_DATABASE_URL 覆盖。整个测试会话开始时重建 schema 并跑迁移，
每个测试结束后清空所有表。
"""

import asyncio
import os
import tempfile
from collections.abc import AsyncIterator
from pathlib import Path

import asyncpg
import pytest
import uvicorn
from httpx import ASGITransport, AsyncClient
from sqlalchemy import text
from sqlalchemy.engine import make_url

TEST_DATABASE_URL = os.environ.get(
    "TEST_DATABASE_URL", "postgresql+asyncpg://player:player@localhost:5432/player_test"
)
os.environ["DATABASE_URL"] = TEST_DATABASE_URL
os.environ["ENV"] = "test"
os.environ["SMS_PROVIDER"] = "console"
os.environ.setdefault("JWT_SECRET", "test-secret-0123456789abcdef0123456789")
os.environ.setdefault("APPLE_BUNDLE_ID", "com.example.test")
# 聊天附件写到临时目录，不碰开发用的 data/uploads。
os.environ["STORAGE_DIR"] = tempfile.mkdtemp(prefix="player-test-uploads-")

from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402

from app.config import get_settings  # noqa: E402
from app.db import dispose_engine, get_engine, get_sessionmaker  # noqa: E402
from app.main import create_app  # noqa: E402
from app.models import Base  # noqa: E402
from app.services.accounts import create_admin  # noqa: E402
from app.services.sms import RecordingSmsSender, get_sms_sender  # noqa: E402
from tests.helpers import new_phone, sms_login  # noqa: E402

SERVER_DIR = Path(__file__).resolve().parent.parent


async def _ensure_database() -> None:
    url = make_url(TEST_DATABASE_URL)
    conn = await asyncpg.connect(
        user=url.username,
        password=url.password,
        host=url.host,
        port=url.port or 5432,
        database="postgres",
    )
    try:
        exists = await conn.fetchval("SELECT 1 FROM pg_database WHERE datname = $1", url.database)
        if not exists:
            await conn.execute(f'CREATE DATABASE "{url.database}"')
    finally:
        await conn.close()


def _alembic_config() -> Config:
    cfg = Config(str(SERVER_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(SERVER_DIR / "alembic"))
    cfg.attributes["configure_logger"] = False
    return cfg


@pytest.fixture(scope="session", autouse=True)
async def database() -> AsyncIterator[None]:
    get_settings.cache_clear()
    await _ensure_database()
    async with get_engine().begin() as conn:
        await conn.execute(text("DROP SCHEMA public CASCADE"))
        await conn.execute(text("CREATE SCHEMA public"))
    await dispose_engine()
    # env.py 里用 asyncio.run，所以放到线程里跑。
    await asyncio.to_thread(command.upgrade, _alembic_config(), "head")
    yield
    await dispose_engine()


@pytest.fixture(autouse=True)
async def _clean_tables() -> AsyncIterator[None]:
    yield
    tables = [t.name for t in Base.metadata.sorted_tables]
    if tables:
        async with get_engine().begin() as conn:
            await conn.execute(text(f"TRUNCATE {', '.join(tables)} RESTART IDENTITY CASCADE"))


@pytest.fixture
async def session():
    async with get_sessionmaker()() as s:
        yield s


@pytest.fixture
def app():
    return create_app()


@pytest.fixture
async def client(app) -> AsyncIterator[AsyncClient]:
    transport = ASGITransport(app=app, client=("203.0.113.10", 50000))
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest.fixture
async def live(app) -> AsyncIterator[tuple[str, AsyncClient]]:
    """跑一个真实的 uvicorn 服务，返回 (WebSocket 地址, 连到它的 HTTP 客户端)。"""
    server = uvicorn.Server(
        uvicorn.Config(app, host="127.0.0.1", port=0, log_level="warning", lifespan="off")
    )
    task = asyncio.create_task(server.serve())
    while not server.started:  # noqa: ASYNC110 uvicorn 没有“已启动”事件可等
        await asyncio.sleep(0.01)
    port = server.servers[0].sockets[0].getsockname()[1]
    async with AsyncClient(base_url=f"http://127.0.0.1:{port}") as http:
        yield f"ws://127.0.0.1:{port}/api/v1/ws", http
    server.should_exit = True
    await task


@pytest.fixture
def sms_sender(app):
    """把短信发送换成记录器，测试里用 sms_sender.last_code(phone) 取验证码。"""
    sender = RecordingSmsSender()
    app.dependency_overrides[get_sms_sender] = lambda: sender
    return sender


@pytest.fixture
def user_login(client, sms_sender):
    """登录一个新的普通用户，返回登录结果。"""

    async def login(phone: str | None = None) -> dict:
        return await sms_login(client, sms_sender, phone or new_phone())

    return login


@pytest.fixture
def admin_login(client, sms_sender):
    """创建并登录一个新的管理员。"""

    async def login(name: str = "客服") -> dict:
        phone = new_phone()
        async with get_sessionmaker()() as s:
            await create_admin(s, phone, name)
        return await sms_login(client, sms_sender, phone)

    return login

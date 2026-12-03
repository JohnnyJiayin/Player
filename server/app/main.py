"""FastAPI 应用入口：uvicorn app.main:app"""

import logging
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import APIRouter, FastAPI

from app.config import get_settings
from app.db import dispose_engine
from app.errors import install_error_handlers
from app.routers import auth, chat, health, ws
from app.services.hub import ConnectionHub

API_PREFIX = "/api/v1"


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    get_settings()  # 启动时就校验配置，生产环境配置不对直接起不来
    yield
    await dispose_engine()


def create_app() -> FastAPI:
    logging.basicConfig(level=logging.INFO)
    app = FastAPI(title="Player API", version="0.1.0", lifespan=lifespan)
    app.state.hub = ConnectionHub()
    install_error_handlers(app)

    app.include_router(health.router)

    api = APIRouter(prefix=API_PREFIX)
    api.include_router(auth.router)
    api.include_router(chat.router)
    api.include_router(ws.router)
    app.include_router(api)
    return app


app = create_app()

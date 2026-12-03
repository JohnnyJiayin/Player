from fastapi import APIRouter
from fastapi.responses import JSONResponse
from sqlalchemy import text

from app.db import get_engine
from app.errors import error_body

router = APIRouter()


@router.get("/healthz")
async def healthz() -> JSONResponse:
    """进程和数据库都正常时返回 200，数据库连不上返回 503。"""
    try:
        async with get_engine().connect() as conn:
            await conn.execute(text("SELECT 1"))
    except Exception:
        return JSONResponse(error_body("db_unavailable", "数据库暂时不可用"), status_code=503)
    return JSONResponse({"status": "ok"})

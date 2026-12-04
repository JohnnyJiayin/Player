"""WebSocket 实时通道（Sprint 1 计划 6.3）。

- 地址：/api/v1/ws?token=<access_token>；令牌无效时用关闭码 4401 关闭
- 服务端推送 message.created / unread.updated
- App 每 25 秒发 {"type": "ping"}，服务端回 {"type": "pong"}；60 秒没收到任何数据就断开
- 发消息只走 HTTP，WebSocket 只用来接收
"""

import asyncio
import json

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from app.db import get_sessionmaker
from app.deps import user_from_token
from app.services.hub import ConnectionHub

router = APIRouter()

CLOSE_UNAUTHORIZED = 4401
CLOSE_IDLE = 4408


@router.websocket("/ws")
async def websocket_endpoint(ws: WebSocket, token: str | None = None) -> None:
    async with get_sessionmaker()() as session:
        user = await user_from_token(session, token)
        user_id, is_admin = (user.id, user.is_admin) if user else (None, False)

    await ws.accept()
    if user_id is None:
        await ws.close(code=CLOSE_UNAUTHORIZED)
        return

    hub: ConnectionHub = ws.app.state.hub
    hub.add(user_id, is_admin, ws)
    try:
        while True:
            try:
                raw = await asyncio.wait_for(ws.receive_text(), timeout=hub.idle_timeout)
            except TimeoutError:
                await ws.close(code=CLOSE_IDLE)
                return
            try:
                data = json.loads(raw)
            except ValueError:
                continue
            if isinstance(data, dict) and data.get("type") == "ping":
                await ws.send_json({"type": "pong"})
    except WebSocketDisconnect:
        pass
    finally:
        hub.remove(user_id, ws)

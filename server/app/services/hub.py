"""WebSocket 连接表（Sprint 1 计划 3.1：单实例，放内存；多实例以后再加 Redis）。"""

import asyncio
import logging
import uuid
from collections import defaultdict
from typing import Any

from fastapi import WebSocket

logger = logging.getLogger(__name__)


class ConnectionHub:
    def __init__(self, idle_timeout: float = 60.0) -> None:
        # 服务端多久没收到任何数据就断开（计划 6.3：60 秒）。
        self.idle_timeout = idle_timeout
        self._by_user: dict[uuid.UUID, set[WebSocket]] = defaultdict(set)
        self._admins: set[WebSocket] = set()

    def add(self, user_id: uuid.UUID, is_admin: bool, ws: WebSocket) -> None:
        self._by_user[user_id].add(ws)
        if is_admin:
            self._admins.add(ws)

    def remove(self, user_id: uuid.UUID, ws: WebSocket) -> None:
        conns = self._by_user.get(user_id)
        if conns is not None:
            conns.discard(ws)
            if not conns:
                del self._by_user[user_id]
        self._admins.discard(ws)

    def connection_count(self) -> int:
        return sum(len(c) for c in self._by_user.values())

    async def send_to_user(self, user_id: uuid.UUID, payload: dict[str, Any]) -> None:
        await self._send_all(set(self._by_user.get(user_id, ())), payload)

    async def send_to_admins(self, payload: dict[str, Any]) -> None:
        await self._send_all(set(self._admins), payload)

    async def close_user(self, user_id: uuid.UUID, code: int) -> None:
        """关掉某个账号的所有连接（账号注销后）。"""
        targets = set(self._by_user.get(user_id, ()))
        results = await asyncio.gather(
            *(ws.close(code=code) for ws in targets), return_exceptions=True
        )
        for result in results:
            if isinstance(result, Exception):
                logger.info("关闭 WebSocket 失败，连接会在接收循环里清理：%s", result)

    async def _send_all(self, targets: set[WebSocket], payload: dict[str, Any]) -> None:
        if not targets:
            return
        results = await asyncio.gather(
            *(ws.send_json(payload) for ws in targets), return_exceptions=True
        )
        for result in results:
            if isinstance(result, Exception):
                logger.info("WebSocket 推送失败，连接会在接收循环里清理：%s", result)

"""WebSocket：跑一个真实的 uvicorn 服务，用 websockets 客户端连接。"""

import asyncio
import json
import uuid
from collections.abc import AsyncIterator

import httpx
import pytest
import uvicorn
from websockets.asyncio.client import ClientConnection, connect
from websockets.exceptions import ConnectionClosed

from tests.helpers import bearer

DELIVERY_DEADLINE = 2.0  # 双方在线时 2 秒内送达（U-02）


@pytest.fixture
async def live(app) -> AsyncIterator[tuple[str, httpx.AsyncClient]]:
    server = uvicorn.Server(
        uvicorn.Config(app, host="127.0.0.1", port=0, log_level="warning", lifespan="off")
    )
    task = asyncio.create_task(server.serve())
    while not server.started:  # noqa: ASYNC110 uvicorn 没有“已启动”事件可等
        await asyncio.sleep(0.01)
    port = server.servers[0].sockets[0].getsockname()[1]
    async with httpx.AsyncClient(base_url=f"http://127.0.0.1:{port}") as http:
        yield f"ws://127.0.0.1:{port}/api/v1/ws", http
    server.should_exit = True
    await task


async def recv_json(ws: ClientConnection, within: float = DELIVERY_DEADLINE) -> dict:
    return json.loads(await asyncio.wait_for(ws.recv(), within))


async def recv_type(ws: ClientConnection, type_: str, within: float = DELIVERY_DEADLINE) -> dict:
    """在 within 秒内收到指定类型的推送（跳过其他类型）。"""
    loop = asyncio.get_running_loop()
    deadline = loop.time() + within
    while True:
        msg = await recv_json(ws, max(0.01, deadline - loop.time()))
        if msg["type"] == type_:
            return msg


async def test_invalid_token_closes_with_4401(live) -> None:
    url, _ = live
    for query in ["?token=garbage", ""]:
        async with connect(url + query) as ws:
            with pytest.raises(ConnectionClosed) as e:
                await ws.recv()
            assert e.value.rcvd is not None
            assert e.value.rcvd.code == 4401


async def test_ping_pong(live, user_login) -> None:
    url, _ = live
    u = await user_login()
    async with connect(f"{url}?token={u['access_token']}") as ws:
        await ws.send(json.dumps({"type": "ping"}))
        assert await recv_json(ws) == {"type": "pong"}


async def test_idle_connection_is_closed(live, app, user_login) -> None:
    url, _ = live
    app.state.hub.idle_timeout = 0.3
    u = await user_login()
    async with connect(f"{url}?token={u['access_token']}") as ws:
        with pytest.raises(ConnectionClosed) as e:
            await asyncio.wait_for(ws.recv(), 3)
        assert e.value.rcvd is not None and e.value.rcvd.code == 4408
    await asyncio.sleep(0.05)
    assert app.state.hub.connection_count() == 0


async def test_message_delivered_to_both_sides_within_2s(live, user_login, admin_login) -> None:
    url, http = live
    u, a, other = await user_login(), await admin_login(), await user_login()
    mine = await http.get("/api/v1/conversations/mine", headers=bearer(u["access_token"]))
    cid = mine.json()["id"]

    async with (
        connect(f"{url}?token={u['access_token']}") as user_ws,
        connect(f"{url}?token={a['access_token']}") as admin_ws,
        connect(f"{url}?token={other['access_token']}") as other_ws,
    ):
        # 用户发：管理员收到消息和未读数，用户自己的连接收到回声。
        cmid = str(uuid.uuid4())
        r = await http.post(
            f"/api/v1/conversations/{cid}/messages",
            json={"client_msg_id": cmid, "text": "播放器连不上"},
            headers=bearer(u["access_token"]),
        )
        assert r.status_code == 201
        got = await recv_type(admin_ws, "message.created")
        assert got["message"]["client_msg_id"] == cmid
        assert got["message"]["text"] == "播放器连不上"
        unread = await recv_type(admin_ws, "unread.updated")
        assert unread == {"type": "unread.updated", "conversation_id": cid, "unread_count": 1}
        echo = await recv_type(user_ws, "message.created")
        assert echo["message"]["id"] == r.json()["id"]

        # 管理员回复：用户 2 秒内收到。
        r2 = await http.post(
            f"/api/v1/conversations/{cid}/messages",
            json={"client_msg_id": str(uuid.uuid4()), "text": "请重启试试"},
            headers=bearer(a["access_token"]),
        )
        assert r2.status_code == 201
        reply = await recv_type(user_ws, "message.created")
        assert reply["message"]["sender_role"] == "admin"
        assert (await recv_type(user_ws, "unread.updated"))["unread_count"] == 1

        # 重复提交不会再推一次。
        dup = await http.post(
            f"/api/v1/conversations/{cid}/messages",
            json={"client_msg_id": cmid, "text": "播放器连不上"},
            headers=bearer(u["access_token"]),
        )
        assert dup.status_code == 200

        # 别的用户什么都收不到。
        with pytest.raises(TimeoutError):
            await recv_json(other_ws, within=0.5)


async def test_read_syncs_unread_to_own_devices(live, user_login, admin_login) -> None:
    url, http = live
    u, a = await user_login(), await admin_login()
    mine = await http.get("/api/v1/conversations/mine", headers=bearer(u["access_token"]))
    cid = mine.json()["id"]
    mid = (
        await http.post(
            f"/api/v1/conversations/{cid}/messages",
            json={"client_msg_id": str(uuid.uuid4()), "text": "hi"},
            headers=bearer(a["access_token"]),
        )
    ).json()["id"]
    async with connect(f"{url}?token={u['access_token']}") as phone2:
        r = await http.post(
            f"/api/v1/conversations/{cid}/read",
            json={"last_read_message_id": int(mid)},
            headers=bearer(u["access_token"]),
        )
        assert r.status_code == 204
        assert (await recv_type(phone2, "unread.updated"))["unread_count"] == 0

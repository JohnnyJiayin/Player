"""注销账号（L-07）：删除账号、会话、消息，不可恢复。"""

import uuid

import pytest
from httpx import AsyncClient
from sqlalchemy import text
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed

from tests.helpers import bearer, recv_type

ME = "/api/v1/me"
MINE = "/api/v1/conversations/mine"


async def _count(session, table: str) -> int:
    return await session.scalar(text(f"SELECT count(*) FROM {table}"))  # noqa: S608 表名是写死的


async def _send(client: AsyncClient, token: str, cid: str, text_: str) -> None:
    r = await client.post(
        f"/api/v1/conversations/{cid}/messages",
        json={"client_msg_id": str(uuid.uuid4()), "text": text_},
        headers=bearer(token),
    )
    assert r.status_code == 201, r.text


async def test_delete_requires_login(client: AsyncClient) -> None:
    assert (await client.delete(ME)).status_code == 401


async def test_delete_removes_account_conversation_messages_and_tokens(
    client: AsyncClient, user_login, admin_login, session
) -> None:
    u, other, a = await user_login(), await user_login(), await admin_login()
    cid = (await client.get(MINE, headers=bearer(u["access_token"]))).json()["id"]
    other_cid = (await client.get(MINE, headers=bearer(other["access_token"]))).json()["id"]
    await _send(client, u["access_token"], cid, "我的问题")
    await _send(client, a["access_token"], cid, "客服的回复")
    await _send(client, other["access_token"], other_cid, "别人的消息")

    r = await client.delete(ME, headers=bearer(u["access_token"]))
    assert r.status_code == 204

    # 账号、会话、会话里双方的消息、刷新令牌都没了；别人的不受影响。
    assert await _count(session, "users") == 2
    assert await _count(session, "conversations") == 1
    assert await _count(session, "messages") == 1
    assert await session.scalar(text("SELECT text FROM messages")) == "别人的消息"
    tokens_left = await session.scalar(
        text("SELECT count(*) FROM refresh_tokens WHERE user_id = :id"), {"id": u["user"]["id"]}
    )
    assert tokens_left == 0
    # 验证码发送记录是限流的依据，不跟着账号删（否则注销一次就能绕过短信限流）。
    assert await _count(session, "sms_codes") == 3

    # 原来的令牌全部失效。
    assert (await client.get(ME, headers=bearer(u["access_token"]))).status_code == 401
    refresh = await client.post("/api/v1/auth/refresh", json={"refresh_token": u["refresh_token"]})
    assert refresh.status_code == 401
    # 管理员的列表里也没有这个会话了。
    rows = (
        await client.get("/api/v1/conversations", headers=bearer(a["access_token"]))
    ).json()["conversations"]
    assert [c["id"] for c in rows] == [other_cid]
    gone = await client.get(
        f"/api/v1/conversations/{cid}/messages", headers=bearer(a["access_token"])
    )
    assert gone.status_code == 404


async def test_same_phone_can_register_again_as_a_new_account(
    client: AsyncClient, user_login, session
) -> None:
    first = await user_login("13912345678")
    cid = (await client.get(MINE, headers=bearer(first["access_token"]))).json()["id"]
    await _send(client, first["access_token"], cid, "旧账号的消息")
    assert (await client.delete(ME, headers=bearer(first["access_token"]))).status_code == 204

    # 注销不会清掉短信限流：60 秒内同一个号码还是不能再发验证码。
    limited = await client.post("/api/v1/auth/sms/send", json={"phone": "13912345678"})
    assert limited.status_code == 429
    assert limited.json()["error"]["code"] == "sms_rate_limited"

    # 过了 60 秒之后再登录，得到的是一个全新的账号。
    await session.execute(
        text("UPDATE sms_codes SET created_at = created_at - interval '2 minutes'")
    )
    await session.commit()
    again = await user_login("13912345678")
    assert again["user"]["id"] != first["user"]["id"]
    mine = (await client.get(MINE, headers=bearer(again["access_token"]))).json()
    assert mine["id"] != cid
    page = await client.get(
        f"/api/v1/conversations/{mine['id']}/messages", headers=bearer(again["access_token"])
    )
    assert page.json()["messages"] == []


async def test_admin_cannot_delete_account_in_app(
    client: AsyncClient, admin_login, session
) -> None:
    a = await admin_login()
    r = await client.delete(ME, headers=bearer(a["access_token"]))
    assert r.status_code == 403
    assert r.json()["error"]["code"] == "admin_cannot_delete"
    assert await _count(session, "users") == 1


async def test_delete_closes_own_sockets_and_tells_admins(live, user_login, admin_login) -> None:
    url, http = live
    u, a = await user_login(), await admin_login()
    cid = (await http.get(MINE, headers=bearer(u["access_token"]))).json()["id"]

    async with (
        connect(f"{url}?token={u['access_token']}") as other_phone,
        connect(f"{url}?token={a['access_token']}") as admin_ws,
    ):
        r = await http.delete(ME, headers=bearer(u["access_token"]))
        assert r.status_code == 204

        assert await recv_type(admin_ws, "conversation.deleted") == {
            "type": "conversation.deleted",
            "conversation_id": cid,
        }
        with pytest.raises(ConnectionClosed) as e:
            await other_phone.recv()
        assert e.value.rcvd is not None and e.value.rcvd.code == 4401

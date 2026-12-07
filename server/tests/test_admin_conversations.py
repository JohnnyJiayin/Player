"""管理员会话列表（M-01）、管理员回复（M-02）、未读角标（M-03）。"""

import uuid

from httpx import AsyncClient

from tests.helpers import bearer

MINE = "/api/v1/conversations/mine"
LIST = "/api/v1/conversations"


async def _open(client: AsyncClient, token: str) -> str:
    return (await client.get(MINE, headers=bearer(token))).json()["id"]


async def _send(client: AsyncClient, token: str, cid: str, text: str) -> dict:
    r = await client.post(
        f"{LIST}/{cid}/messages",
        json={"client_msg_id": str(uuid.uuid4()), "text": text},
        headers=bearer(token),
    )
    assert r.status_code == 201, r.text
    return r.json()


async def _list(client: AsyncClient, token: str, **params) -> dict:
    r = await client.get(LIST, params=params, headers=bearer(token))
    assert r.status_code == 200, r.text
    return r.json()


async def test_list_requires_admin(client: AsyncClient, user_login) -> None:
    assert (await client.get(LIST)).status_code == 401
    u = await user_login()
    r = await client.get(LIST, headers=bearer(u["access_token"]))
    assert r.status_code == 403
    assert r.json()["error"]["code"] == "forbidden"


async def test_list_shows_user_last_message_time_and_unread(
    client: AsyncClient, user_login, admin_login
) -> None:
    a = await admin_login()
    u1, u2, silent = await user_login(), await user_login(), await user_login()
    c1 = await _open(client, u1["access_token"])
    c2 = await _open(client, u2["access_token"])
    await _open(client, silent["access_token"])  # 只打开过聊天页，没发过消息

    await _send(client, u1["access_token"], c1, "播放器连不上")
    await _send(client, u2["access_token"], c2, "怎么升级固件")
    last = await _send(client, u2["access_token"], c2, "在吗")

    page = await _list(client, a["access_token"])
    assert page["has_more"] is False
    # 最新消息在前；没有消息的会话不列出来。
    assert [c["id"] for c in page["conversations"]] == [c2, c1]

    row = page["conversations"][0]
    assert row["user"] == u2["user"]  # 用户名、打码的手机号
    assert row["unread_count"] == 2
    assert row["last_message"]["id"] == last["id"]
    assert row["last_message"]["text"] == "在吗"
    assert row["last_message"]["sender_role"] == "user"
    assert row["last_message_at"] == last["created_at"]
    assert page["conversations"][1]["unread_count"] == 1


async def test_reply_moves_conversation_to_top_and_own_messages_are_not_unread(
    client: AsyncClient, user_login, admin_login
) -> None:
    a = await admin_login()
    u1, u2 = await user_login(), await user_login()
    c1 = await _open(client, u1["access_token"])
    c2 = await _open(client, u2["access_token"])
    await _send(client, u1["access_token"], c1, "第一个用户")
    await _send(client, u2["access_token"], c2, "第二个用户")

    reply = await _send(client, a["access_token"], c1, "您好，请描述一下")  # M-02
    assert reply["sender_role"] == "admin"

    rows = (await _list(client, a["access_token"]))["conversations"]
    assert [c["id"] for c in rows] == [c1, c2]
    assert rows[0]["last_message"]["text"] == "您好，请描述一下"
    assert rows[0]["unread_count"] == 1  # 管理员自己发的不算未读


async def test_opening_conversation_clears_unread_for_all_admins(
    client: AsyncClient, user_login, admin_login
) -> None:
    a1, a2 = await admin_login(), await admin_login()
    u = await user_login()
    cid = await _open(client, u["access_token"])
    await _send(client, u["access_token"], cid, "1")
    newest = await _send(client, u["access_token"], cid, "2")
    assert (await _list(client, a1["access_token"]))["conversations"][0]["unread_count"] == 2

    # M-03：打开会话（标记已读）后清零；管理员共用已读状态。
    r = await client.post(
        f"{LIST}/{cid}/read",
        json={"last_read_message_id": int(newest["id"])},
        headers=bearer(a1["access_token"]),
    )
    assert r.status_code == 204
    for admin in (a1, a2):
        rows = (await _list(client, admin["access_token"]))["conversations"]
        assert rows[0]["unread_count"] == 0

    await _send(client, u["access_token"], cid, "3")
    assert (await _list(client, a2["access_token"]))["conversations"][0]["unread_count"] == 1


async def test_list_pagination(client: AsyncClient, user_login, admin_login) -> None:
    a = await admin_login()
    cids = []
    for i in range(5):
        u = await user_login()
        cid = await _open(client, u["access_token"])
        await _send(client, u["access_token"], cid, f"用户 {i}")
        cids.append(cid)
    newest_first = list(reversed(cids))

    first = await _list(client, a["access_token"], limit=2)
    assert [c["id"] for c in first["conversations"]] == newest_first[:2]
    assert first["has_more"] is True

    second = await _list(
        client, a["access_token"], limit=2, before=first["conversations"][-1]["last_message_at"]
    )
    assert [c["id"] for c in second["conversations"]] == newest_first[2:4]
    assert second["has_more"] is True

    third = await _list(
        client, a["access_token"], limit=2, before=second["conversations"][-1]["last_message_at"]
    )
    assert [c["id"] for c in third["conversations"]] == newest_first[4:]
    assert third["has_more"] is False

    r = await client.get(LIST, params={"limit": 0}, headers=bearer(a["access_token"]))
    assert r.status_code == 400
    capped = await _list(client, a["access_token"], limit=1000)
    assert len(capped["conversations"]) == 5


async def test_get_single_conversation(client: AsyncClient, user_login, admin_login) -> None:
    a, u = await admin_login(), await user_login()
    cid = await _open(client, u["access_token"])
    await _send(client, u["access_token"], cid, "你好")

    r = await client.get(f"{LIST}/{cid}", headers=bearer(a["access_token"]))
    assert r.status_code == 200
    assert r.json() == (await _list(client, a["access_token"]))["conversations"][0]

    # 普通用户不能用这个接口；不存在的会话 404。
    assert (await client.get(f"{LIST}/{cid}", headers=bearer(u["access_token"]))).status_code == 403
    missing = await client.get(f"{LIST}/{uuid.uuid4()}", headers=bearer(a["access_token"]))
    assert missing.status_code == 404
    bad = await client.get(f"{LIST}/not-a-uuid", headers=bearer(a["access_token"]))
    assert bad.status_code == 404

import uuid

from httpx import AsyncClient
from sqlalchemy import text

from tests.helpers import bearer

MINE = "/api/v1/conversations/mine"


def msgs(cid: str) -> str:
    return f"/api/v1/conversations/{cid}/messages"


def read(cid: str) -> str:
    return f"/api/v1/conversations/{cid}/read"


async def _send(client, token, cid, text="你好", client_msg_id=None):
    return await client.post(
        msgs(cid),
        json={"client_msg_id": str(client_msg_id or uuid.uuid4()), "text": text},
        headers=bearer(token),
    )


async def test_mine_creates_conversation_once(client: AsyncClient, user_login) -> None:
    u = await user_login()
    r1 = await client.get(MINE, headers=bearer(u["access_token"]))
    r2 = await client.get(MINE, headers=bearer(u["access_token"]))
    assert r1.status_code == r2.status_code == 200
    assert r1.json()["id"] == r2.json()["id"]
    assert r1.json() == {
        "id": r1.json()["id"],
        "user_id": u["user"]["id"],
        "unread_count": 0,
        "last_message_at": None,
    }


async def test_admin_has_no_own_conversation(client: AsyncClient, admin_login) -> None:
    a = await admin_login()
    r = await client.get(MINE, headers=bearer(a["access_token"]))
    assert r.status_code == 403
    assert r.json()["error"]["code"] == "admin_has_no_own_conversation"


async def test_chat_requires_login(client: AsyncClient) -> None:
    assert (await client.get(MINE)).status_code == 401
    assert (await client.get(msgs(str(uuid.uuid4())))).status_code == 401


async def test_send_and_dedupe_by_client_msg_id(client: AsyncClient, user_login, session) -> None:
    u = await user_login()
    cid = (await client.get(MINE, headers=bearer(u["access_token"]))).json()["id"]
    cmid = uuid.uuid4()
    r = await _send(client, u["access_token"], cid, "  第一条  ", cmid)
    assert r.status_code == 201
    m = r.json()
    assert m["text"] == "第一条"
    assert m["sender_role"] == "user"
    assert m["type"] == "text"
    assert m["client_msg_id"] == str(cmid)
    assert isinstance(m["id"], str) and m["id"].isdigit()
    assert m["created_at"].endswith("Z") or m["created_at"].endswith("+00:00")

    again = await _send(client, u["access_token"], cid, "第一条", cmid)
    assert again.status_code == 200
    assert again.json()["id"] == m["id"]
    assert await session.scalar(text("SELECT count(*) FROM messages")) == 1

    conv = (await client.get(MINE, headers=bearer(u["access_token"]))).json()
    assert conv["last_message_at"] is not None


async def test_text_validation(client: AsyncClient, user_login) -> None:
    u = await user_login()
    cid = (await client.get(MINE, headers=bearer(u["access_token"]))).json()["id"]
    for bad in ["", "   \n ", "字" * 2001]:
        r = await _send(client, u["access_token"], cid, bad)
        assert r.status_code == 400
        assert r.json()["error"]["code"] == "invalid_text"
    assert (await _send(client, u["access_token"], cid, "字" * 2000)).status_code == 201


async def test_users_cannot_see_each_others_conversation(client: AsyncClient, user_login) -> None:
    a, b = await user_login(), await user_login()
    cid = (await client.get(MINE, headers=bearer(a["access_token"]))).json()["id"]
    await _send(client, a["access_token"], cid)
    tb = b["access_token"]
    for r in [
        await client.get(msgs(cid), headers=bearer(tb)),
        await _send(client, tb, cid),
        await client.post(read(cid), json={"last_read_message_id": 1}, headers=bearer(tb)),
        await client.get(msgs(str(uuid.uuid4())), headers=bearer(tb)),
        await client.get(msgs("not-a-uuid"), headers=bearer(tb)),
    ]:
        assert r.status_code == 404
        assert r.json()["error"]["code"] == "not_found"


async def test_admin_can_read_and_write_any_conversation(
    client: AsyncClient, user_login, admin_login
) -> None:
    u, a = await user_login(), await admin_login()
    cid = (await client.get(MINE, headers=bearer(u["access_token"]))).json()["id"]
    await _send(client, u["access_token"], cid, "设备坏了")
    r = await _send(client, a["access_token"], cid, "您好，请描述一下")
    assert r.status_code == 201
    assert r.json()["sender_role"] == "admin"
    page = (await client.get(msgs(cid), headers=bearer(a["access_token"]))).json()
    assert [m["text"] for m in page["messages"]] == ["设备坏了", "您好，请描述一下"]


async def test_pagination(client: AsyncClient, user_login) -> None:
    u = await user_login()
    t = u["access_token"]
    cid = (await client.get(MINE, headers=bearer(t))).json()["id"]
    for i in range(35):
        await _send(client, t, cid, f"m{i}")

    first = (await client.get(msgs(cid), headers=bearer(t))).json()
    assert [m["text"] for m in first["messages"]] == [f"m{i}" for i in range(5, 35)]
    assert first["has_more"] is True

    older = (
        await client.get(
            msgs(cid), params={"before_id": first["messages"][0]["id"]}, headers=bearer(t)
        )
    ).json()
    assert [m["text"] for m in older["messages"]] == [f"m{i}" for i in range(5)]
    assert older["has_more"] is False

    big = (await client.get(msgs(cid), params={"limit": 100}, headers=bearer(t))).json()
    assert len(big["messages"]) == 35 and big["has_more"] is False
    capped = (await client.get(msgs(cid), params={"limit": 10}, headers=bearer(t))).json()
    assert len(capped["messages"]) == 10 and capped["has_more"] is True

    assert (await client.get(msgs(cid), params={"limit": 0}, headers=bearer(t))).status_code == 400


async def test_limit_capped_at_50(client: AsyncClient, user_login) -> None:
    u = await user_login()
    t = u["access_token"]
    cid = (await client.get(MINE, headers=bearer(t))).json()["id"]
    for i in range(52):
        await _send(client, t, cid, f"m{i}")
    page = (await client.get(msgs(cid), params={"limit": 100}, headers=bearer(t))).json()
    assert len(page["messages"]) == 50 and page["has_more"] is True


async def test_unread_counts_and_read(client: AsyncClient, user_login, admin_login) -> None:
    u, a = await user_login(), await admin_login()
    tu, ta = u["access_token"], a["access_token"]
    cid = (await client.get(MINE, headers=bearer(tu))).json()["id"]
    await _send(client, tu, cid, "用户 1")
    ids = [(await _send(client, ta, cid, f"客服 {i}")).json()["id"] for i in range(3)]

    # 自己发的不算未读。
    assert (await client.get(MINE, headers=bearer(tu))).json()["unread_count"] == 3

    r = await client.post(read(cid), json={"last_read_message_id": int(ids[1])}, headers=bearer(tu))
    assert r.status_code == 204
    assert (await client.get(MINE, headers=bearer(tu))).json()["unread_count"] == 1

    # 已读指针不后退。
    await client.post(read(cid), json={"last_read_message_id": 1}, headers=bearer(tu))
    assert (await client.get(MINE, headers=bearer(tu))).json()["unread_count"] == 1

    # 超过最新消息的值被压到最新；之后的新消息仍算未读。
    await client.post(read(cid), json={"last_read_message_id": 10**12}, headers=bearer(tu))
    assert (await client.get(MINE, headers=bearer(tu))).json()["unread_count"] == 0
    await _send(client, ta, cid, "客服 3")
    assert (await client.get(MINE, headers=bearer(tu))).json()["unread_count"] == 1


async def test_admin_read_state_shared_by_all_admins(
    client: AsyncClient, user_login, admin_login, session
) -> None:
    u, a1, a2 = await user_login(), await admin_login(), await admin_login()
    cid = (await client.get(MINE, headers=bearer(u["access_token"]))).json()["id"]
    mid = (await _send(client, u["access_token"], cid)).json()["id"]
    await client.post(
        read(cid), json={"last_read_message_id": int(mid)}, headers=bearer(a1["access_token"])
    )
    value = await session.scalar(text("SELECT admin_last_read_id FROM conversations"))
    assert value == int(mid)
    # a2 和 a1 看到的是同一个已读状态（Sprint 1 按共用设计，见 #3 Q14）。
    assert a2["user"]["role"] == "admin"

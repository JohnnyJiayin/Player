"""聊天里的图片和文件（U-05）：上传、发送、下载、权限、注销时删文件。"""

import uuid
from pathlib import Path

from httpx import AsyncClient

from app.config import get_settings
from tests.helpers import bearer

MINE = "/api/v1/conversations/mine"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64
PDF = b"%PDF-1.4 test"


def uploads(cid: str) -> str:
    return f"/api/v1/conversations/{cid}/attachments"


def msgs(cid: str) -> str:
    return f"/api/v1/conversations/{cid}/messages"


def download(aid: str) -> str:
    return f"/api/v1/attachments/{aid}"


async def _conversation(client: AsyncClient, token: str) -> str:
    return (await client.get(MINE, headers=bearer(token))).json()["id"]


async def _upload(client, token, cid, content=PNG, name="photo.png", kind="image", **fields):
    data = {"kind": kind, **{k: str(v) for k, v in fields.items()}}
    return await client.post(
        uploads(cid),
        files={"file": (name, content, "application/octet-stream")},
        data=data,
        headers=bearer(token),
    )


async def _send(client, token, cid, attachment_id, client_msg_id=None):
    return await client.post(
        msgs(cid),
        json={"client_msg_id": str(client_msg_id or uuid.uuid4()), "attachment_id": attachment_id},
        headers=bearer(token),
    )


def _stored_files() -> list[Path]:
    return [p for p in Path(get_settings().storage_dir).rglob("*") if p.is_file()]


async def test_upload_image_and_send(client: AsyncClient, user_login) -> None:
    u = await user_login()
    token = u["access_token"]
    cid = await _conversation(client, token)

    r = await _upload(client, token, cid, width=800, height=600)
    assert r.status_code == 201, r.text
    a = r.json()
    assert a == {
        "id": a["id"],
        "kind": "image",
        "filename": "photo.png",
        "content_type": "image/png",
        "size": len(PNG),
        "width": 800,
        "height": 600,
    }

    r = await _send(client, token, cid, a["id"])
    assert r.status_code == 201, r.text
    m = r.json()
    assert m["type"] == "image"
    assert m["text"] == ""
    assert m["attachment"] == a

    page = (await client.get(msgs(cid), headers=bearer(token))).json()
    assert page["messages"][-1]["attachment"] == a


async def test_upload_any_file(client: AsyncClient, user_login) -> None:
    u = await user_login()
    cid = await _conversation(client, u["access_token"])
    r = await _upload(client, u["access_token"], cid, PDF, "../../说明书.pdf", "file")
    assert r.status_code == 201, r.text
    a = r.json()
    assert a["kind"] == "file"
    assert a["filename"] == "说明书.pdf"
    assert a["content_type"] == "application/pdf"
    assert a["width"] is None and a["height"] is None

    m = (await _send(client, u["access_token"], cid, a["id"])).json()
    assert m["type"] == "file"


async def test_image_must_be_a_real_image(client: AsyncClient, user_login) -> None:
    u = await user_login()
    cid = await _conversation(client, u["access_token"])
    before = _stored_files()
    r = await _upload(client, u["access_token"], cid, PDF, "fake.png", "image")
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "unsupported_image"
    r = await _upload(client, u["access_token"], cid, kind="video")
    assert r.status_code == 400
    r = await _upload(client, u["access_token"], cid, width=0)
    assert r.status_code == 400
    assert _stored_files() == before


async def test_too_large_is_rejected(client: AsyncClient, user_login, monkeypatch) -> None:
    monkeypatch.setattr(get_settings(), "attachment_max_bytes", 1024)
    u = await user_login()
    cid = await _conversation(client, u["access_token"])
    before = _stored_files()
    r = await _upload(client, u["access_token"], cid, b"x" * 2048, "big.bin", "file")
    assert r.status_code == 413
    assert r.json()["error"]["code"] == "file_too_large"
    assert _stored_files() == before


async def test_upload_requires_access(client: AsyncClient, user_login) -> None:
    a = await user_login()
    b = await user_login()
    cid = await _conversation(client, a["access_token"])
    assert (await _upload(client, b["access_token"], cid)).status_code == 404
    r = await client.post(uploads(cid), files={"file": ("a.png", PNG)})
    assert r.status_code == 401


async def test_send_rules(client: AsyncClient, user_login) -> None:
    a = await user_login()
    b = await user_login()
    cid_a = await _conversation(client, a["access_token"])
    cid_b = await _conversation(client, b["access_token"])
    aid = (await _upload(client, a["access_token"], cid_a)).json()["id"]

    # 同一个 client_msg_id 重发：返回同一条。
    cmid = uuid.uuid4()
    r1 = await _send(client, a["access_token"], cid_a, aid, cmid)
    r2 = await _send(client, a["access_token"], cid_a, aid, cmid)
    assert (r1.status_code, r2.status_code) == (201, 200)
    assert r1.json()["id"] == r2.json()["id"]

    # 同一个附件换个 client_msg_id 再发：不行。
    r = await _send(client, a["access_token"], cid_a, aid)
    assert r.status_code == 409
    assert r.json()["error"]["code"] == "attachment_in_use"

    # 别人的附件：不行。
    r = await _send(client, b["access_token"], cid_b, aid)
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_attachment"
    r = await _send(client, a["access_token"], cid_a, str(uuid.uuid4()))
    assert r.status_code == 400

    # 没有附件的消息仍然要有文字。
    r = await client.post(
        msgs(cid_a), json={"client_msg_id": str(uuid.uuid4())}, headers=bearer(a["access_token"])
    )
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_text"


async def test_download_permissions(client: AsyncClient, user_login, admin_login) -> None:
    a = await user_login()
    b = await user_login()
    admin = await admin_login()
    cid = await _conversation(client, a["access_token"])
    img = (await _upload(client, a["access_token"], cid)).json()
    doc = (await _upload(client, a["access_token"], cid, PDF, "说明书.pdf", "file")).json()

    r = await client.get(download(img["id"]), headers=bearer(a["access_token"]))
    assert r.status_code == 200
    assert r.content == PNG
    assert r.headers["content-type"] == "image/png"
    assert r.headers["content-disposition"].startswith("inline")
    assert "immutable" in r.headers["cache-control"]
    assert r.headers["x-content-type-options"] == "nosniff"

    r = await client.get(download(doc["id"]), headers=bearer(admin["access_token"]))
    assert r.status_code == 200
    assert r.content == PDF
    assert r.headers["content-disposition"].startswith("attachment")
    assert "%E8%AF%B4%E6%98%8E%E4%B9%A6.pdf" in r.headers["content-disposition"]

    r = await client.get(download(img["id"]), headers=bearer(b["access_token"]))
    assert r.status_code == 404
    assert (await client.get(download(img["id"]))).status_code == 401
    r = await client.get(download("not-a-uuid"), headers=bearer(a["access_token"]))
    assert r.status_code == 404


async def test_admin_sends_file_to_user(client: AsyncClient, user_login, admin_login) -> None:
    u = await user_login()
    admin = await admin_login()
    cid = await _conversation(client, u["access_token"])
    r = await _upload(client, admin["access_token"], cid, PDF, "说明书.pdf", "file")
    assert r.status_code == 201
    m = (await _send(client, admin["access_token"], cid, r.json()["id"])).json()
    assert m["sender_role"] == "admin"

    # 用户这边：有一条未读，能下载。
    assert (await client.get(MINE, headers=bearer(u["access_token"]))).json()["unread_count"] == 1
    r = await client.get(download(m["attachment"]["id"]), headers=bearer(u["access_token"]))
    assert r.status_code == 200

    # 管理员会话列表的最后一条带着附件。
    convs = (
        await client.get("/api/v1/conversations", headers=bearer(admin["access_token"]))
    ).json()["conversations"]
    assert convs[0]["last_message"]["attachment"]["filename"] == "说明书.pdf"


async def test_delete_account_removes_files(client: AsyncClient, user_login) -> None:
    u = await user_login()
    cid = await _conversation(client, u["access_token"])
    before = set(_stored_files())
    a = (await _upload(client, u["access_token"], cid)).json()
    await _send(client, u["access_token"], cid, a["id"])
    added = set(_stored_files()) - before
    assert len(added) == 1

    r = await client.delete("/api/v1/me", headers=bearer(u["access_token"]))
    assert r.status_code == 204
    assert not any(p.exists() for p in added)

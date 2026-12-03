import asyncio
import time
import uuid

import jwt
from httpx import AsyncClient
from sqlalchemy import text

from app.services.sms import RecordingSmsSender
from tests.helpers import bearer, new_phone, sms_login

ME = "/api/v1/me"
REFRESH = "/api/v1/auth/refresh"
LOGOUT = "/api/v1/auth/logout"
SECRET = "test-secret-0123456789abcdef0123456789"


async def test_me_with_access_token(client: AsyncClient, sms_sender: RecordingSmsSender) -> None:
    login = await sms_login(client, sms_sender, "13912345678")
    r = await client.get(ME, headers=bearer(login["access_token"]))
    assert r.status_code == 200
    assert r.json() == login["user"]
    assert r.json()["phone_masked"] == "139****5678"


async def test_access_token_claims(client: AsyncClient, sms_sender: RecordingSmsSender) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    claims = jwt.decode(login["access_token"], SECRET, algorithms=["HS256"])
    assert claims["sub"] == login["user"]["id"]
    assert claims["role"] == "user"
    assert claims["exp"] - claims["iat"] == 15 * 60


async def test_me_requires_valid_token(client: AsyncClient) -> None:
    for headers in ({}, bearer("garbage"), {"Authorization": "Basic abc"}):
        r = await client.get(ME, headers=headers)
        assert r.status_code == 401
        assert r.json()["error"]["code"] == "unauthorized"


async def test_expired_access_token(client: AsyncClient, sms_sender: RecordingSmsSender) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    now = int(time.time())
    expired = jwt.encode(
        {"sub": login["user"]["id"], "role": "user", "iat": now - 1000, "exp": now - 10},
        SECRET,
        algorithm="HS256",
    )
    assert (await client.get(ME, headers=bearer(expired))).status_code == 401


async def test_token_signed_with_other_secret(client: AsyncClient) -> None:
    now = int(time.time())
    forged = jwt.encode(
        {"sub": str(uuid.uuid4()), "role": "admin", "iat": now, "exp": now + 60},
        "another-secret-another-secret-another",
        algorithm="HS256",
    )
    assert (await client.get(ME, headers=bearer(forged))).status_code == 401


async def test_token_of_deleted_user(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    await session.execute(text("DELETE FROM users"))
    await session.commit()
    assert (await client.get(ME, headers=bearer(login["access_token"]))).status_code == 401


async def test_refresh_rotates_and_invalidates_old(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    r = await client.post(REFRESH, json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 200
    new = r.json()
    assert new["refresh_token"] != login["refresh_token"]
    assert new["user"]["id"] == login["user"]["id"]
    assert (await client.get(ME, headers=bearer(new["access_token"]))).status_code == 200

    old = await client.post(REFRESH, json={"refresh_token": login["refresh_token"]})
    assert old.status_code == 401
    assert old.json()["error"]["code"] == "invalid_refresh_token"
    r = await client.post(REFRESH, json={"refresh_token": new["refresh_token"]})
    assert r.status_code == 200


async def test_refresh_token_stored_as_hash(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    stored = (await session.execute(text("SELECT token_hash FROM refresh_tokens"))).scalars().all()
    assert login["refresh_token"] not in stored
    assert all(len(h) == 64 for h in stored)


async def test_expired_refresh_token(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    await session.execute(
        text("UPDATE refresh_tokens SET expires_at = now() - interval '1 second'")
    )
    await session.commit()
    r = await client.post(REFRESH, json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 401
    assert r.json()["error"]["code"] == "invalid_refresh_token"


async def test_unknown_refresh_token(client: AsyncClient) -> None:
    r = await client.post(REFRESH, json={"refresh_token": "nope"})
    assert r.status_code == 401
    assert r.json()["error"]["code"] == "invalid_refresh_token"


async def test_concurrent_refresh_only_one_wins(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    results = await asyncio.gather(
        *(client.post(REFRESH, json={"refresh_token": login["refresh_token"]}) for _ in range(3))
    )
    assert sorted(r.status_code for r in results) == [200, 401, 401]


async def test_logout_revokes_refresh_token(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    login = await sms_login(client, sms_sender, new_phone())
    r = await client.post(LOGOUT, json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 204
    r = await client.post(REFRESH, json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 401
    # 未知令牌也返回 204，不泄露令牌是否存在。
    assert (await client.post(LOGOUT, json={"refresh_token": "nope"})).status_code == 204

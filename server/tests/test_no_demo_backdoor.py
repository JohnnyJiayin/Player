"""后端没有演示账号，也没有固定验证码。

App 不连后端时的 Mock 登录（任意手机号 + 123456，13900000000 是管理员）只存在于 App 里，
后端在任何环境、任何 SMS_PROVIDER 下都不认。这里把这一点固定下来，防止以后有人加“方便测试”的后门。
"""

import pytest
from httpx import AsyncClient
from sqlalchemy import text

from app.services.sms import RecordingSmsSender
from tests.helpers import bearer

SEND = "/api/v1/auth/sms/send"
LOGIN = "/api/v1/auth/sms/login"
DEMO_ADMIN_PHONE = "13900000000"
DEMO_CODE = "123456"


async def test_demo_admin_phone_with_fixed_code_is_rejected(client: AsyncClient, session) -> None:
    r = await client.post(LOGIN, json={"phone": DEMO_ADMIN_PHONE, "code": DEMO_CODE})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_code"
    assert await session.scalar(text("SELECT count(*) FROM users")) == 0


async def test_fixed_code_is_rejected_even_after_a_real_code_was_sent(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    assert (await client.post(SEND, json={"phone": DEMO_ADMIN_PHONE})).status_code == 204
    if sms_sender.last_code(DEMO_ADMIN_PHONE) == DEMO_CODE:
        pytest.skip("随机验证码刚好是 123456（百万分之一）")

    r = await client.post(LOGIN, json={"phone": DEMO_ADMIN_PHONE, "code": DEMO_CODE})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_code"
    assert await session.scalar(text("SELECT count(*) FROM users")) == 0


async def test_phone_number_alone_never_grants_admin(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    # 用真实收到的验证码登录演示里的“管理员手机号”：得到的只是普通用户。
    # 管理员只能用命令行 create-admin 写进数据库。
    assert (await client.post(SEND, json={"phone": DEMO_ADMIN_PHONE})).status_code == 204
    r = await client.post(
        LOGIN,
        json={"phone": DEMO_ADMIN_PHONE, "code": sms_sender.last_code(DEMO_ADMIN_PHONE)},
    )
    assert r.status_code == 200
    assert r.json()["user"]["role"] == "user"

    listing = await client.get("/api/v1/conversations", headers=bearer(r.json()["access_token"]))
    assert listing.status_code == 403
    assert listing.json()["error"]["code"] == "forbidden"

import re

import pytest
from httpx import AsyncClient
from sqlalchemy import text

from app.services.sms import RecordingSmsSender
from tests.helpers import new_phone

SEND = "/api/v1/auth/sms/send"
LOGIN = "/api/v1/auth/sms/login"


async def _backdate_codes(session, phone: str, seconds: int) -> None:
    await session.execute(
        text(
            "UPDATE sms_codes SET created_at = created_at - make_interval(secs => :s), "
            "expires_at = expires_at - make_interval(secs => :s) WHERE phone = :p"
        ),
        {"s": seconds, "p": phone},
    )
    await session.commit()


@pytest.mark.parametrize(
    "phone", ["", "1380000000", "138000000000", "12800000000", "+8613800000000", "abcdefghijk"]
)
async def test_send_rejects_invalid_phone(client: AsyncClient, phone: str) -> None:
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_phone"
    assert r.json()["error"]["message"]


async def test_send_ok_sends_six_digit_code(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    phone = new_phone()
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 204
    assert re.fullmatch(r"\d{6}", sms_sender.last_code(phone))


async def test_send_twice_within_60s_is_rate_limited(client: AsyncClient, session) -> None:
    phone = new_phone()
    assert (await client.post(SEND, json={"phone": phone})).status_code == 204
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 429
    err = r.json()["error"]
    assert err["code"] == "sms_rate_limited"
    assert 1 <= err["retry_after"] <= 60
    assert r.headers["Retry-After"] == str(err["retry_after"])

    await _backdate_codes(session, phone, 61)
    assert (await client.post(SEND, json={"phone": phone})).status_code == 204


async def test_send_daily_limit_10(client: AsyncClient, session) -> None:
    phone = new_phone()
    for _ in range(10):
        assert (await client.post(SEND, json={"phone": phone})).status_code == 204
        await _backdate_codes(session, phone, 61)
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "sms_rate_limited"
    assert r.json()["error"]["retry_after"] > 0


async def test_send_ip_limit_20_per_hour(client: AsyncClient) -> None:
    for _ in range(20):
        assert (await client.post(SEND, json={"phone": new_phone()})).status_code == 204
    r = await client.post(SEND, json={"phone": new_phone()})
    assert r.status_code == 429
    assert 3500 < r.json()["error"]["retry_after"] <= 3600


async def test_login_creates_user_once(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    phone = "13800000000"
    await client.post(SEND, json={"phone": phone})
    r = await client.post(LOGIN, json={"phone": phone, "code": sms_sender.last_code(phone)})
    assert r.status_code == 200
    body = r.json()
    assert body["expires_in"] == 900
    assert body["access_token"] and body["refresh_token"]
    assert body["user"]["role"] == "user"
    assert body["user"]["display_name"] == "用户0000"
    assert body["user"]["phone_masked"] == "138****0000"

    await _backdate_codes(session, phone, 61)
    await client.post(SEND, json={"phone": phone})
    r2 = await client.post(LOGIN, json={"phone": phone, "code": sms_sender.last_code(phone)})
    assert r2.json()["user"]["id"] == body["user"]["id"]
    count = await session.scalar(text("SELECT count(*) FROM users"))
    assert count == 1


async def test_code_cannot_be_reused(client: AsyncClient, sms_sender: RecordingSmsSender) -> None:
    phone = new_phone()
    await client.post(SEND, json={"phone": phone})
    code = sms_sender.last_code(phone)
    assert (await client.post(LOGIN, json={"phone": phone, "code": code})).status_code == 200
    r = await client.post(LOGIN, json={"phone": phone, "code": code})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "code_expired"


async def test_expired_code(client: AsyncClient, sms_sender: RecordingSmsSender, session) -> None:
    phone = new_phone()
    await client.post(SEND, json={"phone": phone})
    await _backdate_codes(session, phone, 5 * 60 + 1)
    r = await client.post(LOGIN, json={"phone": phone, "code": sms_sender.last_code(phone)})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "code_expired"


async def test_five_wrong_attempts_lock_the_code(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    phone = new_phone()
    await client.post(SEND, json={"phone": phone})
    code = sms_sender.last_code(phone)
    wrong = f"{(int(code) + 1) % 1_000_000:06d}"
    for _ in range(5):
        r = await client.post(LOGIN, json={"phone": phone, "code": wrong})
        assert r.status_code == 400
        assert r.json()["error"]["code"] == "invalid_code"
    r = await client.post(LOGIN, json={"phone": phone, "code": code})
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "too_many_attempts"


async def test_new_code_resets_attempts(
    client: AsyncClient, sms_sender: RecordingSmsSender, session
) -> None:
    phone = new_phone()
    await client.post(SEND, json={"phone": phone})
    for _ in range(5):
        await client.post(LOGIN, json={"phone": phone, "code": "000000x"})
    await _backdate_codes(session, phone, 61)
    await client.post(SEND, json={"phone": phone})
    r = await client.post(LOGIN, json={"phone": phone, "code": sms_sender.last_code(phone)})
    assert r.status_code == 200


async def test_login_without_code_sent(client: AsyncClient) -> None:
    r = await client.post(LOGIN, json={"phone": new_phone(), "code": "123456"})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_code"


async def test_login_invalid_phone(client: AsyncClient) -> None:
    r = await client.post(LOGIN, json={"phone": "123", "code": "123456"})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_phone"


async def test_malformed_body_uses_unified_error(client: AsyncClient) -> None:
    r = await client.post(LOGIN, json={"phone": 1})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "invalid_request"

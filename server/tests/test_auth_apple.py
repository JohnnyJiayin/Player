import time

import httpx
import pytest
from httpx import AsyncClient
from sqlalchemy import text

from app.services import apple
from tests.helpers import APPLE_KID, apple_token, jwks_of, new_rsa_key

LOGIN = "/api/v1/auth/apple/login"
NONCE = "raw-nonce-abc123"


@pytest.fixture(scope="module")
def key():
    return new_rsa_key()


@pytest.fixture(autouse=True)
def _apple_keys(app, key):
    from jwt.algorithms import RSAAlgorithm

    from tests.helpers import StaticAppleKeys

    public = RSAAlgorithm.from_jwk(jwks_of(key)["keys"][0])
    app.dependency_overrides[apple.get_apple_key_provider] = lambda: StaticAppleKeys(
        {APPLE_KID: public}
    )


async def _login(client: AsyncClient, token: str, nonce: str = NONCE, **extra) -> httpx.Response:
    return await client.post(LOGIN, json={"identity_token": token, "nonce": nonce, **extra})


async def test_apple_login_creates_user_once(client: AsyncClient, key, session) -> None:
    r = await _login(client, apple_token(key, raw_nonce=NONCE), display_name="小明")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["user"]["role"] == "user"
    assert body["user"]["display_name"] == "小明"
    assert body["user"]["phone_masked"] is None

    r2 = await _login(client, apple_token(key, raw_nonce=NONCE))
    assert r2.json()["user"]["id"] == body["user"]["id"]
    assert await session.scalar(text("SELECT count(*) FROM users")) == 1


async def test_apple_default_display_name(client: AsyncClient, key) -> None:
    r = await _login(client, apple_token(key, raw_nonce=NONCE, sub="another.sub"))
    assert r.json()["user"]["display_name"] == "Apple 用户"


@pytest.mark.parametrize(
    "case",
    [
        "forged",
        "expired",
        "wrong_aud",
        "wrong_iss",
        "wrong_nonce",
        "unknown_kid",
        "garbage",
        "hs256",
    ],
)
async def test_apple_rejects_bad_tokens(client: AsyncClient, key, case: str) -> None:
    nonce = NONCE
    match case:
        case "forged":
            token = apple_token(new_rsa_key(), raw_nonce=NONCE)
        case "expired":
            token = apple_token(key, raw_nonce=NONCE, exp_delta=-60)
        case "wrong_aud":
            token = apple_token(key, raw_nonce=NONCE, aud="com.someone.else")
        case "wrong_iss":
            token = apple_token(key, raw_nonce=NONCE, iss="https://evil.example.com")
        case "wrong_nonce":
            token = apple_token(key, raw_nonce=NONCE)
            nonce = "a-different-nonce"
        case "unknown_kid":
            token = apple_token(key, raw_nonce=NONCE, kid="other-kid")
        case "garbage":
            token = "not.a.jwt"
        case "hs256":
            import jwt

            now = int(time.time())
            token = jwt.encode(
                {"iss": apple.APPLE_ISSUER, "aud": "com.example.test", "sub": "x",
                 "iat": now, "exp": now + 60, "nonce": apple.hash_nonce(NONCE)},
                "secret-secret-secret-secret-secret-secret",
                algorithm="HS256",
                headers={"kid": APPLE_KID},
            )
    r = await _login(client, token, nonce)
    assert r.status_code == 401
    assert r.json()["error"]["code"] == "invalid_apple_token"


async def test_raw_nonce_hash_must_match(client: AsyncClient, key) -> None:
    # 令牌里放的是原始 nonce 而不是它的 SHA-256：拒绝。
    token = apple_token(key, raw_nonce=NONCE, nonce=NONCE)
    r = await _login(client, token)
    assert r.status_code == 401


async def test_http_key_provider_fetches_and_caches(key) -> None:
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        return httpx.Response(200, json=jwks_of(key))

    provider = apple.HttpAppleKeyProvider(
        "https://appleid.apple.com/auth/keys", transport=httpx.MockTransport(handler)
    )
    assert await provider.get_key(APPLE_KID) is not None
    assert await provider.get_key(APPLE_KID) is not None
    assert calls == 1

    # 没见过的 kid：间隔内不重复拉取，超过间隔才强制刷新。
    assert await provider.get_key("unknown") is None
    assert calls == 1
    provider._fetched_at -= apple.FORCED_REFRESH_INTERVAL + 1
    assert await provider.get_key("unknown") is None
    assert calls == 2


async def test_apple_unreachable_returns_503(client: AsyncClient, app, key) -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(500)

    provider = apple.HttpAppleKeyProvider("https://x", transport=httpx.MockTransport(handler))
    app.dependency_overrides[apple.get_apple_key_provider] = lambda: provider
    r = await _login(client, apple_token(key, raw_nonce=NONCE))
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "apple_unavailable"

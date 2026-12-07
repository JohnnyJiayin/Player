"""测试工具：Apple 身份令牌签发、常用请求、WebSocket 收包。"""

import asyncio
import hashlib
import json
import time
import uuid
from typing import Any

import jwt
from cryptography.hazmat.primitives.asymmetric import rsa
from httpx import AsyncClient
from jwt.algorithms import RSAAlgorithm
from websockets.asyncio.client import ClientConnection

from app.services.apple import AppleKeyProvider
from app.services.sms import RecordingSmsSender

APPLE_KID = "test-kid-1"
BUNDLE_ID = "com.example.test"


def new_rsa_key() -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


class StaticAppleKeys(AppleKeyProvider):
    def __init__(self, keys: dict[str, Any]) -> None:
        self.keys = keys

    async def get_key(self, kid: str) -> Any | None:
        return self.keys.get(kid)


def jwks_of(key: rsa.RSAPrivateKey, kid: str = APPLE_KID) -> dict:
    jwk = json.loads(RSAAlgorithm.to_jwk(key.public_key()))
    jwk.update({"kid": kid, "alg": "RS256", "use": "sig"})
    return {"keys": [jwk]}


def apple_token(
    key: rsa.RSAPrivateKey,
    *,
    raw_nonce: str,
    sub: str = "001234.apple.sub",
    kid: str = APPLE_KID,
    aud: str = BUNDLE_ID,
    iss: str = "https://appleid.apple.com",
    exp_delta: int = 600,
    nonce: str | None = None,
) -> str:
    now = int(time.time())
    claims = {
        "iss": iss,
        "aud": aud,
        "exp": now + exp_delta,
        "iat": now - 10,
        "sub": sub,
        "nonce": nonce if nonce is not None else hashlib.sha256(raw_nonce.encode()).hexdigest(),
    }
    return jwt.encode(claims, key, algorithm="RS256", headers={"kid": kid})


def new_phone() -> str:
    """每次给一个不同的合法手机号。"""
    return "139" + f"{uuid.uuid4().int % 10**8:08d}"


async def sms_login(client: AsyncClient, sender: RecordingSmsSender, phone: str) -> dict:
    r = await client.post("/api/v1/auth/sms/send", json={"phone": phone})
    assert r.status_code == 204, r.text
    r = await client.post(
        "/api/v1/auth/sms/login", json={"phone": phone, "code": sender.last_code(phone)}
    )
    assert r.status_code == 200, r.text
    return r.json()


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


DELIVERY_DEADLINE = 2.0  # 双方在线时 2 秒内送达（U-02）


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

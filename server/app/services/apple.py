"""Apple 登录身份令牌校验（Sprint 1 计划 WP2）。

从 https://appleid.apple.com/auth/keys 取公钥（缓存），校验 RS256 签名、iss、aud、有效期，
以及 nonce == SHA-256(App 传来的原始 nonce)。校验通过后用 sub 找账号。
"""

import hashlib
import hmac
import json
import time
from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any

import httpx
import jwt
from jwt.algorithms import RSAAlgorithm

from app.config import get_settings
from app.errors import ApiError

APPLE_ISSUER = "https://appleid.apple.com"
KEYS_TTL_SECONDS = 24 * 3600
# 遇到没见过的 kid 时最多这么久强制刷新一次公钥，防止被伪造的 kid 刷爆请求。
FORCED_REFRESH_INTERVAL = 60


def invalid_apple_token() -> ApiError:
    return ApiError(401, "invalid_apple_token", "Apple 登录失败，请重试")


class AppleKeyProvider(ABC):
    @abstractmethod
    async def get_key(self, kid: str) -> Any | None:
        """返回 kid 对应的 RSA 公钥；没有时返回 None。"""


class HttpAppleKeyProvider(AppleKeyProvider):
    """从 Apple 拉 JWKS 并缓存。"""

    def __init__(self, url: str, *, transport: httpx.AsyncBaseTransport | None = None) -> None:
        self._url = url
        self._transport = transport
        self._keys: dict[str, Any] = {}
        self._fetched_at = 0.0

    async def _refresh(self) -> None:
        async with httpx.AsyncClient(transport=self._transport, timeout=5) as client:
            resp = await client.get(self._url)
            resp.raise_for_status()
            data = resp.json()
        self._keys = {
            k["kid"]: RSAAlgorithm.from_jwk(json.dumps(k))
            for k in data.get("keys", [])
            if k.get("kty") == "RSA" and "kid" in k
        }
        self._fetched_at = time.monotonic()

    async def get_key(self, kid: str) -> Any | None:
        age = time.monotonic() - self._fetched_at
        if not self._keys or age > KEYS_TTL_SECONDS:
            await self._refresh()
        elif kid not in self._keys and age > FORCED_REFRESH_INTERVAL:
            await self._refresh()
        return self._keys.get(kid)


_provider: AppleKeyProvider | None = None


def get_apple_key_provider() -> AppleKeyProvider:
    """FastAPI 依赖；测试里用 dependency_overrides 换成固定公钥。"""
    global _provider
    if _provider is None:
        _provider = HttpAppleKeyProvider(get_settings().apple_keys_url)
    return _provider


@dataclass(frozen=True)
class AppleIdentity:
    sub: str


def hash_nonce(raw_nonce: str) -> str:
    return hashlib.sha256(raw_nonce.encode()).hexdigest()


async def verify_identity_token(
    provider: AppleKeyProvider, identity_token: str, raw_nonce: str
) -> AppleIdentity:
    try:
        header = jwt.get_unverified_header(identity_token)
    except jwt.PyJWTError as e:
        raise invalid_apple_token() from e
    kid = header.get("kid")
    if header.get("alg") != "RS256" or not isinstance(kid, str):
        raise invalid_apple_token()

    try:
        key = await provider.get_key(kid)
    except httpx.HTTPError as e:
        raise ApiError(503, "apple_unavailable", "暂时无法连接 Apple，请稍后再试") from e
    if key is None:
        raise invalid_apple_token()

    try:
        claims = jwt.decode(
            identity_token,
            key,
            algorithms=["RS256"],
            audience=get_settings().apple_bundle_id,
            issuer=APPLE_ISSUER,
            options={"require": ["iss", "aud", "exp", "iat", "sub", "nonce"]},
        )
    except jwt.PyJWTError as e:
        raise invalid_apple_token() from e

    nonce = claims.get("nonce")
    if not isinstance(nonce, str) or not hmac.compare_digest(nonce, hash_nonce(raw_nonce)):
        raise invalid_apple_token()
    sub = claims.get("sub")
    if not isinstance(sub, str) or not sub:
        raise invalid_apple_token()
    return AppleIdentity(sub=sub)

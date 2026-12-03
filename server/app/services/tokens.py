"""登录凭证（Sprint 1 计划 3.1）。

- 访问令牌：JWT（HS256），15 分钟，带 sub（用户 id）和 role
- 刷新令牌：随机串，30 天，库里只存 SHA-256；每次刷新都换新的，旧的作废
"""

import hashlib
import secrets
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta

import jwt
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.errors import ApiError
from app.models.account import RefreshToken, User
from app.models.base import utcnow

ACCESS_TOKEN_TTL = timedelta(minutes=15)
REFRESH_TOKEN_TTL = timedelta(days=30)
JWT_ALGORITHM = "HS256"


@dataclass(frozen=True)
class AccessClaims:
    user_id: uuid.UUID
    role: str


@dataclass(frozen=True)
class IssuedTokens:
    access_token: str
    refresh_token: str
    expires_in: int


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def create_access_token(user: User, *, now: datetime | None = None) -> str:
    now = now or utcnow()
    payload = {
        "sub": str(user.id),
        "role": user.role,
        "iat": int(now.timestamp()),
        "exp": int((now + ACCESS_TOKEN_TTL).timestamp()),
    }
    return jwt.encode(payload, get_settings().jwt_secret, algorithm=JWT_ALGORITHM)


def decode_access_token(token: str) -> AccessClaims | None:
    """无效或过期时返回 None。"""
    try:
        payload = jwt.decode(
            token,
            get_settings().jwt_secret,
            algorithms=[JWT_ALGORITHM],
            options={"require": ["sub", "role", "exp"]},
        )
        return AccessClaims(user_id=uuid.UUID(payload["sub"]), role=str(payload["role"]))
    except (jwt.PyJWTError, ValueError):
        return None


async def issue_tokens(session: AsyncSession, user: User) -> IssuedTokens:
    """签发一对新令牌。调用方负责 commit。"""
    raw = secrets.token_urlsafe(32)
    session.add(
        RefreshToken(
            user_id=user.id,
            token_hash=hash_token(raw),
            expires_at=utcnow() + REFRESH_TOKEN_TTL,
        )
    )
    return IssuedTokens(
        access_token=create_access_token(user),
        refresh_token=raw,
        expires_in=int(ACCESS_TOKEN_TTL.total_seconds()),
    )


def _invalid_refresh() -> ApiError:
    return ApiError(401, "invalid_refresh_token", "登录已过期，请重新登录")


async def rotate_refresh_token(session: AsyncSession, raw: str) -> tuple[User, IssuedTokens]:
    """用刷新令牌换一对新令牌，旧的立即作废。并发刷新同一个令牌时只有一个会成功。"""
    now = utcnow()
    row = await session.scalar(
        select(RefreshToken).where(RefreshToken.token_hash == hash_token(raw)).with_for_update()
    )
    if row is None or row.revoked_at is not None or row.expires_at <= now:
        raise _invalid_refresh()
    user = await session.get(User, row.user_id)
    if user is None:
        raise _invalid_refresh()
    row.revoked_at = now
    tokens = await issue_tokens(session, user)
    await session.commit()
    return user, tokens


async def revoke_refresh_token(session: AsyncSession, raw: str) -> None:
    row = await session.scalar(
        select(RefreshToken).where(RefreshToken.token_hash == hash_token(raw))
    )
    if row is not None and row.revoked_at is None:
        row.revoked_at = utcnow()
        await session.commit()

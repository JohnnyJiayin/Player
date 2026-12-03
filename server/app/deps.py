"""鉴权依赖：Authorization: Bearer <access_token>，无效或过期返回 401。"""

from typing import Annotated

from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.ext.asyncio import AsyncSession

from app.db import get_session
from app.errors import unauthorized
from app.models.account import User
from app.services.tokens import decode_access_token

_bearer = HTTPBearer(auto_error=False)

SessionDep = Annotated[AsyncSession, Depends(get_session)]


async def user_from_token(session: AsyncSession, token: str | None) -> User | None:
    if not token:
        return None
    claims = decode_access_token(token)
    if claims is None:
        return None
    return await session.get(User, claims.user_id)


async def get_current_user(
    session: SessionDep,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
) -> User:
    user = await user_from_token(session, credentials.credentials if credentials else None)
    if user is None:
        raise unauthorized()
    return user


CurrentUser = Annotated[User, Depends(get_current_user)]

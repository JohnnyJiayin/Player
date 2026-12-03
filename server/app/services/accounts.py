"""账号：首次登录自动注册（角色 user），管理员只能用命令行创建。"""

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.account import ROLE_ADMIN, ROLE_USER, User

DISPLAY_NAME_MAX = 64


def default_phone_name(phone: str) -> str:
    return f"用户{phone[-4:]}"


def mask_phone(phone: str | None) -> str | None:
    if not phone:
        return None
    return f"{phone[:3]}****{phone[-4:]}"


async def get_or_create_by_phone(session: AsyncSession, phone: str) -> User:
    user = await session.scalar(select(User).where(User.phone == phone))
    if user is not None:
        return user
    user = User(phone=phone, role=ROLE_USER, display_name=default_phone_name(phone))
    return await _insert_or_reload(session, user, User.phone == phone)


async def get_or_create_by_apple(
    session: AsyncSession, sub: str, display_name: str | None
) -> User:
    user = await session.scalar(select(User).where(User.apple_sub == sub))
    if user is not None:
        return user
    name = (display_name or "").strip()[:DISPLAY_NAME_MAX] or "Apple 用户"
    user = User(apple_sub=sub, role=ROLE_USER, display_name=name)
    return await _insert_or_reload(session, user, User.apple_sub == sub)


async def _insert_or_reload(session: AsyncSession, user: User, where) -> User:
    """并发首次登录时，唯一约束冲突的一方改为读取已有账号。"""
    try:
        async with session.begin_nested():
            session.add(user)
    except IntegrityError:
        existing = await session.scalar(select(User).where(where))
        if existing is None:
            raise
        return existing
    return user


class AdminExistsAsUserError(Exception):
    pass


async def create_admin(session: AsyncSession, phone: str, name: str) -> User:
    """创建管理员；手机号已是管理员时只更新名字。已是普通用户时拒绝（避免把用户会话变成管理员的）。"""
    user = await session.scalar(select(User).where(User.phone == phone))
    if user is not None:
        if user.role != ROLE_ADMIN:
            raise AdminExistsAsUserError(phone)
        user.display_name = name
    else:
        user = User(phone=phone, role=ROLE_ADMIN, display_name=name)
        session.add(user)
    await session.commit()
    return user

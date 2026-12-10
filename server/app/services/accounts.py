"""账号：首次登录自动注册（角色 user），管理员只能用命令行创建；注销账号（L-07）。"""

import uuid
from dataclasses import dataclass, field

from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.errors import ApiError
from app.models.account import ROLE_ADMIN, ROLE_USER, User
from app.models.chat import Attachment, Conversation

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


@dataclass(frozen=True)
class DeletedAccount:
    user_id: uuid.UUID
    # 这个账号的会话（没聊过天的账号为 None），用来通知在线的管理员把它从列表里去掉。
    conversation_id: uuid.UUID | None
    # 会话里的图片 / 文件在存储里的 key：数据库里的行跟着会话删了，文件要另外删。
    storage_keys: list[str] = field(default_factory=list)


async def delete_account(session: AsyncSession, user: User) -> DeletedAccount:
    """注销账号（L-07）：删除账号、会话、消息和登录凭证，不可恢复。

    会话、消息、附件、刷新令牌靠外键的 ON DELETE CASCADE 跟着账号一起删；
    附件在存储里的文件由调用方按返回的 storage_keys 删除（数据库提交之后再删）。
    管理员账号是后台创建的，不能在 App 里注销：删掉它会连带删掉它在所有用户会话里的回复。

    验证码发送记录（sms_codes）不删：它不属于账号（没注册的号码也有），是短信限流的依据。
    删掉的话，反复“登录 → 注销”就能绕过每个号码 60 秒一次、每天 10 次的限制。
    """
    if user.is_admin:
        raise ApiError(403, "admin_cannot_delete", "管理员账号不能在 App 内注销，请联系后台处理")
    conversation_id = await session.scalar(
        select(Conversation.id).where(Conversation.user_id == user.id)
    )
    storage_keys = (
        list(
            (
                await session.scalars(
                    select(Attachment.storage_key).where(
                        Attachment.conversation_id == conversation_id
                    )
                )
            ).all()
        )
        if conversation_id is not None
        else []
    )
    await session.execute(delete(User).where(User.id == user.id))
    await session.commit()
    return DeletedAccount(
        user_id=user.id, conversation_id=conversation_id, storage_keys=storage_keys
    )

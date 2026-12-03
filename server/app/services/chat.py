"""会话与消息（Sprint 1 计划 WP3）。权限只在后端判断。"""

import uuid
from dataclasses import dataclass
from typing import NoReturn

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.errors import ApiError, not_found
from app.models.account import ROLE_ADMIN, ROLE_USER, User
from app.models.base import utcnow
from app.models.chat import Conversation, Message

TEXT_MAX = 2000
PAGE_DEFAULT = 30
PAGE_MAX = 50


def _missing(what: str) -> NoReturn:
    """刚插入/刚确认存在的行读不到：不应该发生，按 500 处理。"""
    raise RuntimeError(f"{what}读取失败")


async def get_or_create_own_conversation(session: AsyncSession, user: User) -> Conversation:
    if user.is_admin:
        raise ApiError(403, "admin_has_no_own_conversation", "管理员没有自己的咨询会话")
    stmt = (
        insert(Conversation)
        .values(id=uuid.uuid4(), user_id=user.id, created_at=utcnow(),
                user_last_read_id=0, admin_last_read_id=0)
        .on_conflict_do_nothing(index_elements=[Conversation.user_id])
    )
    await session.execute(stmt)
    await session.commit()
    return await session.scalar(
        select(Conversation).where(Conversation.user_id == user.id)
    ) or _missing("会话")


async def get_accessible_conversation(
    session: AsyncSession, user: User, conversation_id: str
) -> Conversation:
    """普通用户只能访问自己的会话，别人的返回 404；管理员能访问所有会话。"""
    try:
        cid = uuid.UUID(conversation_id)
    except ValueError as e:
        raise not_found() from e
    conv = await session.get(Conversation, cid)
    if conv is None or (not user.is_admin and conv.user_id != user.id):
        raise not_found()
    return conv


async def unread_count(session: AsyncSession, conv: Conversation, viewer_is_admin: bool) -> int:
    """普通用户：id 大于 user_last_read_id 的管理员消息数；管理员反过来。"""
    if viewer_is_admin:
        other_role, last_read = ROLE_USER, conv.admin_last_read_id
    else:
        other_role, last_read = ROLE_ADMIN, conv.user_last_read_id
    count = await session.scalar(
        select(func.count()).where(
            Message.conversation_id == conv.id,
            Message.sender_role == other_role,
            Message.id > last_read,
        )
    )
    return int(count or 0)


@dataclass(frozen=True)
class Page:
    messages: list[Message]
    has_more: bool


async def list_messages(
    session: AsyncSession, conv: Conversation, before_id: int | None, limit: int | None
) -> Page:
    """返回 before_id 之前最近的 limit 条，从旧到新。"""
    limit = PAGE_DEFAULT if limit is None else limit
    if limit < 1:
        raise ApiError(400, "invalid_request", "请求格式不正确")
    limit = min(limit, PAGE_MAX)
    stmt = select(Message).where(Message.conversation_id == conv.id)
    if before_id is not None:
        stmt = stmt.where(Message.id < before_id)
    rows = list((await session.scalars(stmt.order_by(Message.id.desc()).limit(limit + 1))).all())
    has_more = len(rows) > limit
    rows = rows[:limit]
    rows.reverse()
    return Page(messages=rows, has_more=has_more)


def clean_text(text: str) -> str:
    text = text.strip()
    if not text or len(text) > TEXT_MAX:
        raise ApiError(400, "invalid_text", f"消息不能为空，最多 {TEXT_MAX} 字")
    return text


async def send_message(
    session: AsyncSession, sender: User, conv: Conversation, client_msg_id: uuid.UUID, text: str
) -> tuple[Message, bool]:
    """写入一条消息。按 (sender_id, client_msg_id) 去重：重复时返回已有那条，created=False。"""
    text = clean_text(text)
    now = utcnow()
    stmt = (
        insert(Message)
        .values(
            conversation_id=conv.id,
            sender_id=sender.id,
            sender_role=sender.role,
            client_msg_id=client_msg_id,
            type="text",
            text=text,
            created_at=now,
        )
        .on_conflict_do_nothing(index_elements=[Message.sender_id, Message.client_msg_id])
        .returning(Message.id)
    )
    new_id = await session.scalar(stmt)
    if new_id is None:
        existing = await session.scalar(
            select(Message).where(
                Message.sender_id == sender.id, Message.client_msg_id == client_msg_id
            )
        ) or _missing("消息")
        if existing.conversation_id != conv.id:
            raise ApiError(409, "client_msg_id_conflict", "消息编号重复，请重新发送")
        return existing, False

    conv.last_message_at = now
    await session.commit()
    message = await session.get(Message, new_id) or _missing("消息")
    return message, True


async def mark_read(
    session: AsyncSession, viewer: User, conv: Conversation, last_read_message_id: int
) -> None:
    """已读指针只前进不后退，且不超过会话里最新的消息。"""
    latest = await session.scalar(
        select(func.max(Message.id)).where(Message.conversation_id == conv.id)
    )
    target = min(last_read_message_id, latest or 0)
    if viewer.is_admin:
        conv.admin_last_read_id = max(conv.admin_last_read_id, target)
    else:
        conv.user_last_read_id = max(conv.user_last_read_id, target)
    await session.commit()

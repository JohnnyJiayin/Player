import uuid
from datetime import datetime

from sqlalchemy import (
    BigInteger,
    DateTime,
    ForeignKey,
    Identity,
    Index,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base, CreatedAtMixin


class Conversation(CreatedAtMixin, Base):
    """每个普通用户一个会话，对象固定是管理员。

    所有管理员共用一个会话列表和已读状态（#3 Q14 未定时的默认做法）。
    """

    __tablename__ = "conversations"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), unique=True
    )
    last_message_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    user_last_read_id: Mapped[int] = mapped_column(BigInteger, default=0)
    admin_last_read_id: Mapped[int] = mapped_column(BigInteger, default=0)


class Message(CreatedAtMixin, Base):
    __tablename__ = "messages"
    __table_args__ = (
        UniqueConstraint("sender_id", "client_msg_id"),
        Index("ix_messages_conversation_id_id", "conversation_id", "id"),
    )

    # bigserial：排序和分页游标。
    id: Mapped[int] = mapped_column(BigInteger, Identity(), primary_key=True)
    conversation_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("conversations.id", ondelete="CASCADE")
    )
    sender_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    sender_role: Mapped[str] = mapped_column(String(16))
    client_msg_id: Mapped[uuid.UUID]
    type: Mapped[str] = mapped_column(String(16), default="text")
    text: Mapped[str] = mapped_column(Text)

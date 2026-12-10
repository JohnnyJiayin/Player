import uuid
from datetime import datetime

from sqlalchemy import (
    BigInteger,
    DateTime,
    ForeignKey,
    Identity,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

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


# 附件种类：image 在聊天里直接显示，file 显示文件名、点开下载。
ATTACHMENT_IMAGE = "image"
ATTACHMENT_FILE = "file"


class Attachment(CreatedAtMixin, Base):
    """聊天里的图片 / 文件（U-05）。先上传拿到 id，再发一条引用它的消息。

    文件内容不在数据库里，在存储（services/storage.py）里，按 storage_key 存取。
    会话删除（用户注销）时跟着删，存储里的文件由注销流程删除。
    """

    __tablename__ = "attachments"

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    conversation_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("conversations.id", ondelete="CASCADE"), index=True
    )
    uploader_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    kind: Mapped[str] = mapped_column(String(16))
    filename: Mapped[str] = mapped_column(String(255))
    content_type: Mapped[str] = mapped_column(String(255))
    size: Mapped[int] = mapped_column(BigInteger)
    # 图片的宽高（App 上传时告诉后端，用来在图片下载完之前占好位置）；文件为 None。
    width: Mapped[int | None] = mapped_column(Integer)
    height: Mapped[int | None] = mapped_column(Integer)
    storage_key: Mapped[str] = mapped_column(String(255), unique=True)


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
    # text / image / file。image、file 的消息 text 为空，内容在 attachment 里。
    type: Mapped[str] = mapped_column(String(16), default="text")
    text: Mapped[str] = mapped_column(Text)
    # 一个附件只能被一条消息引用。
    attachment_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("attachments.id", ondelete="SET NULL"), unique=True
    )
    attachment: Mapped[Attachment | None] = relationship(lazy="selectin")

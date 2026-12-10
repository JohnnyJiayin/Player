"""接口数据结构（Sprint 1 计划 6.2；会话列表是 Sprint 2 新增）。"""

import uuid
from datetime import datetime

from pydantic import BaseModel, Field

from app.models.account import User
from app.models.chat import Attachment, Message
from app.services.accounts import mask_phone
from app.services.chat import ConversationSummary
from app.services.tokens import IssuedTokens


class UserOut(BaseModel):
    id: str
    role: str
    display_name: str
    phone_masked: str | None

    @classmethod
    def of(cls, user: User) -> "UserOut":
        return cls(
            id=str(user.id),
            role=user.role,
            display_name=user.display_name,
            phone_masked=mask_phone(user.phone),
        )


class LoginResult(BaseModel):
    access_token: str
    refresh_token: str
    expires_in: int
    user: UserOut

    @classmethod
    def of(cls, user: User, tokens: IssuedTokens) -> "LoginResult":
        return cls(
            access_token=tokens.access_token,
            refresh_token=tokens.refresh_token,
            expires_in=tokens.expires_in,
            user=UserOut.of(user),
        )


class SmsSendIn(BaseModel):
    phone: str = Field(max_length=32)


class SmsLoginIn(BaseModel):
    phone: str = Field(max_length=32)
    code: str = Field(max_length=16)


class AppleLoginIn(BaseModel):
    identity_token: str = Field(max_length=8192)
    nonce: str = Field(min_length=1, max_length=256)
    display_name: str | None = Field(default=None, max_length=256)


class RefreshIn(BaseModel):
    refresh_token: str = Field(max_length=256)


class ConversationOut(BaseModel):
    id: str
    user_id: str
    unread_count: int
    last_message_at: datetime | None


class AttachmentOut(BaseModel):
    """图片 / 文件。内容用 GET /attachments/{id} 下载（要带访问令牌）。"""

    id: str
    kind: str  # image / file
    filename: str
    content_type: str
    size: int
    width: int | None
    height: int | None

    @classmethod
    def of(cls, a: Attachment) -> "AttachmentOut":
        return cls(
            id=str(a.id),
            kind=a.kind,
            filename=a.filename,
            content_type=a.content_type,
            size=a.size,
            width=a.width,
            height=a.height,
        )


class MessageOut(BaseModel):
    id: str  # bigserial 用字符串传，避免 JS 精度问题
    conversation_id: str
    sender_id: str
    sender_role: str
    client_msg_id: str
    type: str  # text / image / file
    text: str  # image、file 消息为空字符串
    created_at: datetime
    attachment: AttachmentOut | None = None

    @classmethod
    def of(cls, m: Message) -> "MessageOut":
        return cls(
            id=str(m.id),
            conversation_id=str(m.conversation_id),
            sender_id=str(m.sender_id),
            sender_role=m.sender_role,
            client_msg_id=str(m.client_msg_id),
            type=m.type,
            text=m.text,
            created_at=m.created_at,
            attachment=AttachmentOut.of(m.attachment) if m.attachment else None,
        )


class ConversationSummaryOut(BaseModel):
    """管理员会话列表里的一行（M-01）。"""

    id: str
    user: UserOut
    unread_count: int
    last_message_at: datetime | None
    last_message: MessageOut | None

    @classmethod
    def of(cls, s: "ConversationSummary") -> "ConversationSummaryOut":
        return cls(
            id=str(s.conversation.id),
            user=UserOut.of(s.user),
            unread_count=s.unread_count,
            last_message_at=s.conversation.last_message_at,
            last_message=MessageOut.of(s.last_message) if s.last_message else None,
        )


class ConversationListOut(BaseModel):
    conversations: list[ConversationSummaryOut]
    has_more: bool


class MessagePage(BaseModel):
    messages: list[MessageOut]
    has_more: bool


class SendMessageIn(BaseModel):
    """文字消息传 text；图片 / 文件消息传先上传拿到的 attachment_id，text 不用传。"""

    client_msg_id: uuid.UUID
    text: str = Field(default="", max_length=10_000)
    attachment_id: uuid.UUID | None = None


class ReadIn(BaseModel):
    last_read_message_id: int = Field(ge=0)

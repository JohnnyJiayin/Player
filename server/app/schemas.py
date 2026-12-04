"""接口数据结构（Sprint 1 计划 6.2）。"""

import uuid
from datetime import datetime

from pydantic import BaseModel, Field

from app.models.account import User
from app.models.chat import Message
from app.services.accounts import mask_phone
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


class MessageOut(BaseModel):
    id: str  # bigserial 用字符串传，避免 JS 精度问题
    conversation_id: str
    sender_id: str
    sender_role: str
    client_msg_id: str
    type: str
    text: str
    created_at: datetime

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
        )


class MessagePage(BaseModel):
    messages: list[MessageOut]
    has_more: bool


class SendMessageIn(BaseModel):
    client_msg_id: uuid.UUID
    text: str = Field(max_length=10_000)


class ReadIn(BaseModel):
    last_read_message_id: int = Field(ge=0)

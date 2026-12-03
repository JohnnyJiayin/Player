"""接口数据结构（Sprint 1 计划 6.2）。"""

from pydantic import BaseModel, Field

from app.models.account import User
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

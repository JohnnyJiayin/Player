"""数据表。新加的模型要在这里导入，Alembic 才能看到。"""

from app.models.account import RefreshToken, SmsCode, User
from app.models.base import Base
from app.models.chat import Attachment, Conversation, Message

__all__ = ["Attachment", "Base", "Conversation", "Message", "RefreshToken", "SmsCode", "User"]

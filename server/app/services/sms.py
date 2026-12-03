"""短信验证码（Sprint 1 计划 WP2）。

规则：
- 手机号只收中国大陆 11 位（^1[3-9]\\d{9}$）
- 验证码 6 位数字，5 分钟有效，最多输错 5 次
- 同一手机号 60 秒内只能发一次，每天（北京时间自然日）最多 10 次；同一 IP 每小时最多 20 次

短信服务商还没定（#3），现在只有 console 实现：验证码打到日志。
ENV=production 时配置校验会拒绝 console。
"""

import hashlib
import hmac
import logging
import re
import secrets
from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from datetime import timedelta, timezone
from math import ceil

from sqlalchemy import func, select, text
from sqlalchemy.ext.asyncio import AsyncSession

from app.config import get_settings
from app.errors import ApiError
from app.models.account import SmsCode
from app.models.base import utcnow

logger = logging.getLogger(__name__)

PHONE_RE = re.compile(r"^1[3-9]\d{9}$")
CODE_RE = re.compile(r"^\d{6}$")
CODE_TTL = timedelta(minutes=5)
MAX_ATTEMPTS = 5
PHONE_COOLDOWN = timedelta(seconds=60)
PHONE_DAILY_LIMIT = 10
IP_WINDOW = timedelta(hours=1)
IP_LIMIT = 20
CHINA_TZ = timezone(timedelta(hours=8))


class SmsSender(ABC):
    @abstractmethod
    async def send_code(self, phone: str, code: str) -> None: ...


class ConsoleSmsSender(SmsSender):
    """开发用：验证码只打到日志。"""

    async def send_code(self, phone: str, code: str) -> None:
        logger.warning("[console SMS] %s 的验证码：%s", phone, code)


@dataclass
class RecordingSmsSender(SmsSender):
    """测试用：记住发出的验证码。"""

    sent: list[tuple[str, str]] = field(default_factory=list)

    async def send_code(self, phone: str, code: str) -> None:
        self.sent.append((phone, code))

    def last_code(self, phone: str) -> str:
        return next(c for p, c in reversed(self.sent) if p == phone)


_console_sender = ConsoleSmsSender()


def get_sms_sender() -> SmsSender:
    """FastAPI 依赖。接入真实服务商后在这里按 SMS_PROVIDER 选实现。"""
    provider = get_settings().sms_provider
    if provider == "console":
        return _console_sender
    raise ApiError(503, "sms_unavailable", "短信服务暂不可用，请稍后再试")


def invalid_phone() -> ApiError:
    return ApiError(400, "invalid_phone", "请输入正确的手机号")


def check_phone(phone: str) -> str:
    phone = phone.strip()
    if not PHONE_RE.fullmatch(phone):
        raise invalid_phone()
    return phone


def hash_code(phone: str, code: str) -> str:
    key = get_settings().jwt_secret.encode()
    return hmac.new(key, f"{phone}:{code}".encode(), hashlib.sha256).hexdigest()


def _rate_limited(retry_after: timedelta) -> ApiError:
    seconds = max(1, ceil(retry_after.total_seconds()))
    return ApiError(429, "sms_rate_limited", "发送太频繁，请稍后再试", retry_after=seconds)


async def send_code(session: AsyncSession, sender: SmsSender, phone: str, ip: str | None) -> None:
    phone = check_phone(phone)
    now = utcnow()

    # 同一手机号的并发请求排队执行，避免同时通过限流检查。
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtext(:k))"), {"k": f"sms:{phone}"}
    )

    last_sent = await session.scalar(
        select(func.max(SmsCode.created_at)).where(SmsCode.phone == phone)
    )
    if last_sent is not None and now - last_sent < PHONE_COOLDOWN:
        raise _rate_limited(last_sent + PHONE_COOLDOWN - now)

    day_start = now.astimezone(CHINA_TZ).replace(hour=0, minute=0, second=0, microsecond=0)
    sent_today = await session.scalar(
        select(func.count()).where(SmsCode.phone == phone, SmsCode.created_at >= day_start)
    )
    if sent_today >= PHONE_DAILY_LIMIT:
        raise _rate_limited(day_start + timedelta(days=1) - now)

    if ip:
        window_start = now - IP_WINDOW
        rows = (
            await session.scalars(
                select(SmsCode.created_at)
                .where(SmsCode.ip == ip, SmsCode.created_at > window_start)
                .order_by(SmsCode.created_at)
            )
        ).all()
        if len(rows) >= IP_LIMIT:
            raise _rate_limited(rows[0] + IP_WINDOW - now)

    code = f"{secrets.randbelow(1_000_000):06d}"
    session.add(
        SmsCode(
            phone=phone,
            code_hash=hash_code(phone, code),
            expires_at=now + CODE_TTL,
            ip=ip,
            created_at=now,
        )
    )
    await session.flush()
    await sender.send_code(phone, code)
    await session.commit()


async def verify_code(session: AsyncSession, phone: str, code: str) -> str:
    """校验通过返回手机号，验证码随即作废。失败时抛对应的 ApiError（错误次数会先提交）。"""
    phone = check_phone(phone)
    code = code.strip()
    now = utcnow()

    row = await session.scalar(
        select(SmsCode)
        .where(SmsCode.phone == phone)
        .order_by(SmsCode.created_at.desc())
        .limit(1)
        .with_for_update()
    )
    if row is None:
        raise ApiError(400, "invalid_code", "验证码不正确")
    if row.attempts >= MAX_ATTEMPTS:
        raise ApiError(429, "too_many_attempts", "验证码错误次数太多，请重新获取")
    if row.expires_at <= now:
        raise ApiError(400, "code_expired", "验证码已过期，请重新获取")
    matched = CODE_RE.fullmatch(code) and hmac.compare_digest(row.code_hash, hash_code(phone, code))
    if not matched:
        row.attempts += 1
        await session.commit()
        raise ApiError(400, "invalid_code", "验证码不正确")

    row.expires_at = now  # 用过就作废
    return phone


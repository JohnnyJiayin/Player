"""配置：全部来自环境变量（Sprint 1 计划 3.1）。"""

from functools import lru_cache
from typing import Literal

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

DEV_JWT_SECRET = "dev-only-secret-change-me-0123456789abcdef"  # noqa: S105 仅开发默认值


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "postgresql+asyncpg://player:player@localhost:5432/player"
    jwt_secret: str = DEV_JWT_SECRET
    env: Literal["development", "test", "production"] = "development"
    sms_provider: str = "console"
    apple_bundle_id: str = "com.example.bt_remote"

    # 以下不是计划要求的环境变量，给测试留的口子，一般不用改。
    apple_keys_url: str = "https://appleid.apple.com/auth/keys"

    @model_validator(mode="after")
    def _check_production(self) -> "Settings":
        if self.env == "production":
            if self.jwt_secret == DEV_JWT_SECRET or len(self.jwt_secret) < 32:
                raise ValueError("生产环境必须设置至少 32 位的 JWT_SECRET")
            if self.sms_provider == "console":
                raise ValueError("生产环境不能使用 console 短信（验证码只会打到日志）")
        return self

    @property
    def is_production(self) -> bool:
        return self.env == "production"


@lru_cache
def get_settings() -> Settings:
    return Settings()

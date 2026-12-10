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
    sms_provider: Literal["console", "aliyun"] = "console"
    apple_bundle_id: str = "com.example.btRemote"

    # 聊天里的图片和文件（U-05）存在这个目录下；Docker 里是一个卷，见 docker-compose.yml。
    storage_dir: str = "data/uploads"
    # 单个文件的大小上限（字节）。
    attachment_max_bytes: int = 20 * 1024 * 1024

    # SMS_PROVIDER=aliyun 时必填（阿里云短信服务，#67）。AccessKey 用只有短信发送权限的 RAM 子账号。
    aliyun_access_key_id: str = ""
    aliyun_access_key_secret: str = ""
    aliyun_sms_sign_name: str = ""
    aliyun_sms_template_code: str = ""
    aliyun_sms_endpoint: str = "https://dysmsapi.aliyuncs.com/"

    # 以下不是计划要求的环境变量，给测试留的口子，一般不用改。
    apple_keys_url: str = "https://appleid.apple.com/auth/keys"

    @model_validator(mode="after")
    def _check_sms(self) -> "Settings":
        if self.sms_provider == "aliyun":
            required = {
                "ALIYUN_ACCESS_KEY_ID": self.aliyun_access_key_id,
                "ALIYUN_ACCESS_KEY_SECRET": self.aliyun_access_key_secret,
                "ALIYUN_SMS_SIGN_NAME": self.aliyun_sms_sign_name,
                "ALIYUN_SMS_TEMPLATE_CODE": self.aliyun_sms_template_code,
            }
            missing = [name for name, value in required.items() if not value.strip()]
            if missing:
                raise ValueError(f"SMS_PROVIDER=aliyun 时必须设置：{'、'.join(missing)}")
        return self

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

import pytest
from pydantic import ValidationError

from app.config import DEV_JWT_SECRET, Settings

ALIYUN = {
    "aliyun_access_key_id": "test-id",
    "aliyun_access_key_secret": "test-secret",
    "aliyun_sms_sign_name": "测试签名",
    "aliyun_sms_template_code": "SMS_000000",
}


def test_production_rejects_console_sms() -> None:
    with pytest.raises(ValidationError, match="console"):
        Settings(env="production", jwt_secret="x" * 40, sms_provider="console")


def test_production_rejects_default_jwt_secret() -> None:
    with pytest.raises(ValidationError, match="JWT_SECRET"):
        Settings(env="production", jwt_secret=DEV_JWT_SECRET, sms_provider="aliyun", **ALIYUN)


def test_development_allows_console_sms() -> None:
    assert Settings(env="development", sms_provider="console").sms_provider == "console"


def test_aliyun_sms_requires_all_credentials() -> None:
    with pytest.raises(ValidationError, match="ALIYUN_ACCESS_KEY_SECRET、ALIYUN_SMS_TEMPLATE_CODE"):
        Settings(
            sms_provider="aliyun",
            aliyun_access_key_id="test-id",
            aliyun_access_key_secret="",
            aliyun_sms_sign_name="测试签名",
            aliyun_sms_template_code=" ",
        )


def test_production_accepts_aliyun_sms() -> None:
    settings = Settings(env="production", jwt_secret="x" * 40, sms_provider="aliyun", **ALIYUN)
    assert settings.sms_provider == "aliyun"


def test_unknown_sms_provider_is_rejected_at_startup() -> None:
    with pytest.raises(ValidationError):
        Settings(sms_provider="tencent")

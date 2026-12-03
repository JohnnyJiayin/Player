import pytest
from pydantic import ValidationError

from app.config import DEV_JWT_SECRET, Settings


def test_production_rejects_console_sms() -> None:
    with pytest.raises(ValidationError, match="console"):
        Settings(env="production", jwt_secret="x" * 40, sms_provider="console")


def test_production_rejects_default_jwt_secret() -> None:
    with pytest.raises(ValidationError, match="JWT_SECRET"):
        Settings(env="production", jwt_secret=DEV_JWT_SECRET, sms_provider="aliyun")


def test_development_allows_console_sms() -> None:
    assert Settings(env="development", sms_provider="console").sms_provider == "console"

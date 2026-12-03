import asyncio
import os
import sys
from pathlib import Path

from httpx import AsyncClient

from app.services.sms import RecordingSmsSender
from tests.helpers import sms_login

SERVER_DIR = Path(__file__).resolve().parent.parent


async def _run_cli(*args: str) -> tuple[int, str]:
    proc = await asyncio.create_subprocess_exec(
        sys.executable, "-m", "app.cli", *args,
        cwd=SERVER_DIR,
        env=os.environ.copy(),
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
    )
    out, _ = await proc.communicate()
    return proc.returncode or 0, out.decode()


async def test_create_admin_then_login_as_admin(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    code, out = await _run_cli("create-admin", "--phone", "13800000000", "--name", "客服")
    assert code == 0, out
    login = await sms_login(client, sms_sender, "13800000000")
    assert login["user"]["role"] == "admin"
    assert login["user"]["display_name"] == "客服"


async def test_create_admin_refuses_existing_user(
    client: AsyncClient, sms_sender: RecordingSmsSender
) -> None:
    await sms_login(client, sms_sender, "13800000001")
    code, out = await _run_cli("create-admin", "--phone", "13800000001", "--name", "客服")
    assert code == 1
    assert "普通用户" in out


async def test_create_admin_validates_phone() -> None:
    code, _ = await _run_cli("create-admin", "--phone", "123", "--name", "客服")
    assert code == 2

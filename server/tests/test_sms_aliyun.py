"""阿里云短信（#67）。不真的发短信：用 httpx.MockTransport 扮演阿里云。"""

import json
import logging
import re
from urllib.parse import parse_qs

import httpx
import pytest
from httpx import AsyncClient

from app.config import Settings
from app.errors import ApiError
from app.services.aliyun_sms import AliyunSmsSender, sign
from app.services.sms import ConsoleSmsSender, build_sms_sender, get_sms_sender
from tests.helpers import new_phone

SEND = "/api/v1/auth/sms/send"
LOGIN = "/api/v1/auth/sms/login"
SECRET = "test-access-key-secret"  # 测试用的假密钥


class FakeAliyun:
    """记录收到的请求，按设定的结果应答。"""

    def __init__(self) -> None:
        self.requests: list[httpx.Request] = []
        self.forms: list[dict[str, str]] = []
        self.reply: dict | str = {"Code": "OK", "Message": "OK", "RequestId": "R1", "BizId": "B1"}
        self.status = 200
        self.network_down = False

    def handle(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        self.forms.append({k: v[0] for k, v in parse_qs(request.content.decode()).items()})
        if self.network_down:
            raise httpx.ConnectError("connection refused")
        if isinstance(self.reply, str):
            return httpx.Response(self.status, text=self.reply)
        return httpx.Response(self.status, json=self.reply)

    def fail_with(self, code: str, message: str = "错误", status: int = 200) -> None:
        self.reply = {"Code": code, "Message": message, "RequestId": "R2"}
        self.status = status

    def last_code(self) -> str:
        return json.loads(self.forms[-1]["TemplateParam"])["code"]


@pytest.fixture
def aliyun() -> FakeAliyun:
    return FakeAliyun()


@pytest.fixture
def sender(aliyun: FakeAliyun) -> AliyunSmsSender:
    return AliyunSmsSender(
        access_key_id="test-id",
        access_key_secret=SECRET,
        sign_name="播放器遥控",
        template_code="SMS_123456789",
        transport=httpx.MockTransport(aliyun.handle),
    )


@pytest.fixture
def aliyun_app(app, sender: AliyunSmsSender):
    """让接口用阿里云发送器（假的阿里云）。"""
    app.dependency_overrides[get_sms_sender] = lambda: sender
    return app


def test_signature_matches_aliyun_documented_example() -> None:
    # 阿里云文档“请求签名”里的示例：AccessKeySecret 是 testSecret，结果是下面这个签名。
    params = {
        "AccessKeyId": "testId",
        "Action": "SendSms",
        "Format": "XML",
        "OutId": "123",
        "PhoneNumbers": "15300000001",
        "RegionId": "cn-hangzhou",
        "SignName": "阿里云短信测试专用",
        "SignatureMethod": "HMAC-SHA1",
        "SignatureNonce": "45e25e9b-0a6f-4070-8c85-2956eda1b466",
        "SignatureVersion": "1.0",
        "TemplateCode": "SMS_71390007",
        "TemplateParam": '{"customer":"test"}',
        "Timestamp": "2017-07-12T02:42:19Z",
        "Version": "2017-05-25",
    }
    assert sign(params, "testSecret", method="GET") == "zJDF+Lrzhj/ThnlvIToysFRq6t4="


async def test_send_posts_signed_request(sender: AliyunSmsSender, aliyun: FakeAliyun) -> None:
    await sender.send_code("13812345678", "042617")

    request = aliyun.requests[0]
    assert request.method == "POST"
    assert str(request.url) == "https://dysmsapi.aliyuncs.com/"
    form = aliyun.forms[0]
    assert form["Action"] == "SendSms"
    assert form["Version"] == "2017-05-25"
    assert form["Format"] == "JSON"
    assert form["AccessKeyId"] == "test-id"
    assert form["PhoneNumbers"] == "13812345678"
    assert form["SignName"] == "播放器遥控"
    assert form["TemplateCode"] == "SMS_123456789"
    assert json.loads(form["TemplateParam"]) == {"code": "042617"}
    assert re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", form["Timestamp"])

    # 签名能用同一个密钥验出来；密钥本身不在请求里。
    signature = form.pop("Signature")
    assert signature == sign(form, SECRET, method="POST")
    assert SECRET not in request.content.decode()
    assert SECRET not in str(request.url)


async def test_each_request_uses_a_new_nonce(sender: AliyunSmsSender, aliyun: FakeAliyun) -> None:
    await sender.send_code("13812345678", "111111")
    await sender.send_code("13812345678", "222222")
    assert aliyun.forms[0]["SignatureNonce"] != aliyun.forms[1]["SignatureNonce"]


@pytest.mark.parametrize(
    ("aliyun_code", "status", "code"),
    [
        ("isv.BUSINESS_LIMIT_CONTROL", 429, "sms_rate_limited"),  # 频率超限
        ("isv.MOBILE_NUMBER_ILLEGAL", 400, "invalid_phone"),  # 号码无效
        ("isv.AMOUNT_NOT_ENOUGH", 503, "sms_unavailable"),  # 余额不足
        ("isv.SMS_TEMPLATE_ILLEGAL", 503, "sms_unavailable"),
        ("SignatureDoesNotMatch", 503, "sms_unavailable"),
    ],
)
async def test_aliyun_errors_map_to_api_errors(
    sender: AliyunSmsSender, aliyun: FakeAliyun, aliyun_code: str, status: int, code: str
) -> None:
    aliyun.fail_with(aliyun_code)
    with pytest.raises(ApiError) as e:
        await sender.send_code("13812345678", "123456")
    assert e.value.status_code == status
    assert e.value.code == code
    assert e.value.message
    assert (e.value.retry_after is not None) == (status == 429)


async def test_network_error_and_bad_response_are_unavailable(
    sender: AliyunSmsSender, aliyun: FakeAliyun
) -> None:
    aliyun.network_down = True
    with pytest.raises(ApiError) as e:
        await sender.send_code("13812345678", "123456")
    assert (e.value.status_code, e.value.code) == (503, "sms_unavailable")

    aliyun.network_down = False
    aliyun.reply, aliyun.status = "<html>502 Bad Gateway</html>", 502
    with pytest.raises(ApiError) as e:
        await sender.send_code("13812345678", "123456")
    assert (e.value.status_code, e.value.code) == (503, "sms_unavailable")


async def test_failure_log_has_reason_but_no_secrets(
    sender: AliyunSmsSender, aliyun: FakeAliyun, caplog: pytest.LogCaptureFixture
) -> None:
    aliyun.fail_with("isv.AMOUNT_NOT_ENOUGH", "账户余额不足")
    with caplog.at_level(logging.WARNING), pytest.raises(ApiError):
        await sender.send_code("13812345678", "654321")
    assert "isv.AMOUNT_NOT_ENOUGH" in caplog.text
    assert "138****5678" in caplog.text
    assert "13812345678" not in caplog.text
    assert "654321" not in caplog.text
    assert SECRET not in caplog.text


async def test_login_with_code_sent_through_aliyun(
    client: AsyncClient, aliyun_app, aliyun: FakeAliyun
) -> None:
    phone = new_phone()
    assert (await client.post(SEND, json={"phone": phone})).status_code == 204
    assert aliyun.forms[-1]["PhoneNumbers"] == phone

    r = await client.post(LOGIN, json={"phone": phone, "code": aliyun.last_code()})
    assert r.status_code == 200
    assert r.json()["user"]["phone_masked"] == f"{phone[:3]}****{phone[-4:]}"


async def test_send_failure_returns_unified_error_and_does_not_use_up_the_cooldown(
    client: AsyncClient, aliyun_app, aliyun: FakeAliyun
) -> None:
    phone = new_phone()
    aliyun.fail_with("isv.AMOUNT_NOT_ENOUGH", "账户余额不足")
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 503
    assert r.json() == {
        "error": {"code": "sms_unavailable", "message": "短信服务暂不可用，请稍后再试"}
    }

    aliyun.fail_with("isv.BUSINESS_LIMIT_CONTROL", "触发分钟级流控")
    r = await client.post(SEND, json={"phone": phone})
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "sms_rate_limited"
    assert r.json()["error"]["retry_after"] == 60
    assert r.headers["Retry-After"] == "60"

    # 没发出去的不算数：恢复后马上可以再发，并且能用新验证码登录。
    aliyun.reply, aliyun.status = {"Code": "OK", "Message": "OK"}, 200
    assert (await client.post(SEND, json={"phone": phone})).status_code == 204
    r = await client.post(LOGIN, json={"phone": phone, "code": aliyun.last_code()})
    assert r.status_code == 200


def test_sender_is_chosen_by_sms_provider() -> None:
    assert isinstance(build_sms_sender(Settings(sms_provider="console")), ConsoleSmsSender)

    sender = build_sms_sender(
        Settings(
            sms_provider="aliyun",
            aliyun_access_key_id="id",
            aliyun_access_key_secret="secret",
            aliyun_sms_sign_name="签名",
            aliyun_sms_template_code="SMS_1",
        )
    )
    assert isinstance(sender, AliyunSmsSender)
    assert (sender.access_key_id, sender.sign_name, sender.template_code) == ("id", "签名", "SMS_1")

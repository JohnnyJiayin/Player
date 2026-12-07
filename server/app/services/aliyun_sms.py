"""阿里云短信服务（#67）：用 SendSms 接口发验证码。

直接用 httpx 调接口，不引入阿里云 SDK。请求签名是阿里云 RPC 风格（HMAC-SHA1），
算法见阿里云文档“请求签名”；tests/test_sms_aliyun.py 里用文档的示例数据校验过。

要先在阿里云控制台准备好（见 server/README.md）：
- 短信签名（SignName）和验证码模板（TemplateCode），模板里只有一个变量 ${code}
- 只有短信发送权限的 RAM 子账号 AccessKey
"""

import base64
import hashlib
import hmac
import json
import logging
import uuid
from dataclasses import dataclass
from urllib.parse import quote

import httpx

from app.errors import ApiError
from app.models.base import utcnow
from app.services.accounts import mask_phone
from app.services.sms import SmsSender, invalid_phone

logger = logging.getLogger(__name__)

API_VERSION = "2017-05-25"
DEFAULT_ENDPOINT = "https://dysmsapi.aliyuncs.com/"

# 阿里云对单个号码的流控（默认 1 条/分钟、5 条/小时、10 条/天）。
_RATE_LIMITED = {"isv.BUSINESS_LIMIT_CONTROL"}
_INVALID_PHONE = {"isv.MOBILE_NUMBER_ILLEGAL"}
# 触发阿里云流控时让 App 等这么久再试（阿里云不告诉我们具体要等多久）。
RATE_LIMIT_RETRY_AFTER = 60


def percent_encode(value: str) -> str:
    """阿里云要求的 URL 编码：RFC 3986，空格是 %20，* 是 %2A，~ 不编码。"""
    return quote(value, safe="-_.~")


def sign(params: dict[str, str], access_key_secret: str, method: str = "POST") -> str:
    """RPC 签名：参数按名字排序拼成规范化字符串，再用 HMAC-SHA1 签名。"""
    canonical = "&".join(
        f"{percent_encode(k)}={percent_encode(v)}" for k, v in sorted(params.items())
    )
    string_to_sign = f"{method}&{percent_encode('/')}&{percent_encode(canonical)}"
    digest = hmac.new(
        f"{access_key_secret}&".encode(), string_to_sign.encode(), hashlib.sha1
    ).digest()
    return base64.b64encode(digest).decode()


def _unavailable() -> ApiError:
    return ApiError(503, "sms_unavailable", "短信服务暂不可用，请稍后再试")


@dataclass
class AliyunSmsSender(SmsSender):
    access_key_id: str
    access_key_secret: str
    sign_name: str
    template_code: str
    endpoint: str = DEFAULT_ENDPOINT
    region: str = "cn-hangzhou"
    timeout: float = 10.0
    # 测试里换成 httpx.MockTransport，不真的发短信。
    transport: httpx.AsyncBaseTransport | None = None

    def build_params(self, phone: str, code: str) -> dict[str, str]:
        params = {
            "AccessKeyId": self.access_key_id,
            "Action": "SendSms",
            "Format": "JSON",
            "PhoneNumbers": phone,
            "RegionId": self.region,
            "SignName": self.sign_name,
            "SignatureMethod": "HMAC-SHA1",
            "SignatureNonce": str(uuid.uuid4()),
            "SignatureVersion": "1.0",
            "TemplateCode": self.template_code,
            "TemplateParam": json.dumps({"code": code}, separators=(",", ":")),
            "Timestamp": utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
            "Version": API_VERSION,
        }
        params["Signature"] = sign(params, self.access_key_secret)
        return params

    async def send_code(self, phone: str, code: str) -> None:
        """发送失败时抛统一格式的 ApiError（App 直接显示 message）。

        日志里只记阿里云的错误码和打码的手机号，不记验证码和 AccessKey。
        """
        params = self.build_params(phone, code)
        try:
            async with httpx.AsyncClient(timeout=self.timeout, transport=self.transport) as http:
                response = await http.post(self.endpoint, data=params)
            body = response.json()
        except (httpx.HTTPError, ValueError) as e:
            logger.error("阿里云短信请求失败（%s）：%s", mask_phone(phone), type(e).__name__)
            raise _unavailable() from e

        result = body.get("Code") if isinstance(body, dict) else None
        if result == "OK":
            return

        message = body.get("Message") if isinstance(body, dict) else None
        request_id = body.get("RequestId") if isinstance(body, dict) else None
        if result in _RATE_LIMITED:
            logger.warning("阿里云短信流控（%s）：%s", mask_phone(phone), message)
            raise ApiError(
                429,
                "sms_rate_limited",
                "发送太频繁，请稍后再试",
                retry_after=RATE_LIMIT_RETRY_AFTER,
            )
        if result in _INVALID_PHONE:
            logger.warning("阿里云短信：号码无效（%s）", mask_phone(phone))
            raise invalid_phone()
        # 余额不足（isv.AMOUNT_NOT_ENOUGH）、签名或模板没通过审核、AccessKey 没权限等：
        # 用户解决不了，统一提示稍后再试；具体原因看这条日志。
        logger.error(
            "阿里云短信发送失败（%s）：HTTP %s Code=%s Message=%s RequestId=%s",
            mask_phone(phone),
            response.status_code,
            result,
            message,
            request_id,
        )
        raise _unavailable()

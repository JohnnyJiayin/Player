"""统一错误格式（Sprint 1 计划 6.1）：

    {"error": {"code": "sms_rate_limited", "message": "发送太频繁，请稍后再试", "retry_after": 42}}

message 是可以直接显示给用户的中文；retry_after 只在限流时有。
"""

import logging

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

logger = logging.getLogger(__name__)


class ApiError(Exception):
    def __init__(
        self,
        status_code: int,
        code: str,
        message: str,
        *,
        retry_after: int | None = None,
    ) -> None:
        super().__init__(code)
        self.status_code = status_code
        self.code = code
        self.message = message
        self.retry_after = retry_after


def error_body(code: str, message: str, retry_after: int | None = None) -> dict:
    error: dict = {"code": code, "message": message}
    if retry_after is not None:
        error["retry_after"] = retry_after
    return {"error": error}


def unauthorized() -> ApiError:
    return ApiError(401, "unauthorized", "登录已过期，请重新登录")


def not_found() -> ApiError:
    return ApiError(404, "not_found", "内容不存在")


_HTTP_DEFAULTS: dict[int, tuple[str, str]] = {
    400: ("bad_request", "请求不正确"),
    401: ("unauthorized", "登录已过期，请重新登录"),
    403: ("forbidden", "没有权限"),
    404: ("not_found", "内容不存在"),
    405: ("method_not_allowed", "不支持的请求方式"),
}


def install_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(ApiError)
    async def _api_error(_: Request, exc: ApiError) -> JSONResponse:
        headers = {"Retry-After": str(exc.retry_after)} if exc.retry_after is not None else None
        return JSONResponse(
            error_body(exc.code, exc.message, exc.retry_after),
            status_code=exc.status_code,
            headers=headers,
        )

    @app.exception_handler(StarletteHTTPException)
    async def _http_error(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        code, message = _HTTP_DEFAULTS.get(exc.status_code, ("error", "请求失败"))
        return JSONResponse(error_body(code, message), status_code=exc.status_code)

    @app.exception_handler(RequestValidationError)
    async def _validation_error(_: Request, exc: RequestValidationError) -> JSONResponse:
        return JSONResponse(error_body("invalid_request", "请求格式不正确"), status_code=400)

    @app.exception_handler(Exception)
    async def _unexpected(_: Request, exc: Exception) -> JSONResponse:
        logger.exception("Unhandled error", exc_info=exc)
        body = error_body("internal_error", "服务器出错了，请稍后再试")
        return JSONResponse(body, status_code=500)

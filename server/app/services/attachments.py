"""聊天里的图片和文件（U-05）：上传、权限、下载。

流程：App 先 POST /conversations/{id}/attachments 上传（multipart），拿到附件 id；
再发一条消息，带上 attachment_id。上传和发消息分开，所以上传可以显示进度、失败重传，
发消息仍然按 client_msg_id 去重。
"""

import mimetypes
import os
import uuid

from fastapi import Request
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.datastructures import UploadFile

from app.errors import ApiError, not_found
from app.models.account import User
from app.models.chat import ATTACHMENT_FILE, ATTACHMENT_IMAGE, Attachment, Conversation
from app.services.storage import Storage, TooLarge, new_key

# multipart 里除了文件本身，表单字段和边界占的字节。
_FORM_OVERHEAD = 64 * 1024
_MAX_DIMENSION = 100_000
_FILENAME_MAX = 255


def too_large(max_bytes: int) -> ApiError:
    return ApiError(413, "file_too_large", f"文件不能超过 {max_bytes // (1024 * 1024)}MB")


def sniff_image(head: bytes) -> str | None:
    """按文件头判断是不是 App 能直接显示的图片，返回 MIME 类型。"""
    if head.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if head.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if head[:6] in (b"GIF87a", b"GIF89a"):
        return "image/gif"
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return "image/webp"
    return None


def clean_filename(name: str | None) -> str:
    """去掉路径和控制字符，最长 255 字（保留扩展名）。"""
    name = (name or "").replace("\\", "/").rsplit("/", 1)[-1]
    name = "".join(c for c in name if c.isprintable()).strip()
    if not name or name in {".", ".."}:
        return "file"
    if len(name) > _FILENAME_MAX:
        root, ext = os.path.splitext(name)
        ext = ext[:20]
        name = root[: _FILENAME_MAX - len(ext)] + ext
    return name


def _dimension(value: object) -> int | None:
    if value is None or value == "":
        return None
    try:
        n = int(str(value))
    except ValueError as e:
        raise ApiError(400, "invalid_request", "请求格式不正确") from e
    if not 1 <= n <= _MAX_DIMENSION:
        raise ApiError(400, "invalid_request", "请求格式不正确")
    return n


async def upload(
    request: Request,
    session: AsyncSession,
    storage: Storage,
    uploader: User,
    conv: Conversation,
    max_bytes: int,
) -> Attachment:
    """读 multipart 表单（file、kind、width、height），存文件，写一行 attachments。

    表单不在路由参数里声明：那样 FastAPI 会在鉴权之前就把整个请求体收下来。
    这里先看 Content-Length，太大的直接拒绝，不接收。
    """
    length = request.headers.get("content-length")
    if length is None or not length.isdigit():
        raise ApiError(411, "length_required", "请求格式不正确")
    if int(length) > max_bytes + _FORM_OVERHEAD:
        raise too_large(max_bytes)

    async with request.form(max_files=1, max_fields=10) as form:
        file = form.get("file")
        if not isinstance(file, UploadFile):
            raise ApiError(400, "invalid_request", "请求格式不正确")
        kind = form.get("kind") or ATTACHMENT_FILE
        if kind not in (ATTACHMENT_IMAGE, ATTACHMENT_FILE):
            raise ApiError(400, "invalid_request", "请求格式不正确")
        filename = clean_filename(file.filename)

        head = await file.read(16)
        await file.seek(0)
        if kind == ATTACHMENT_IMAGE:
            content_type = sniff_image(head)
            if content_type is None:
                raise ApiError(400, "unsupported_image", "图片格式不支持，请作为文件发送")
            width, height = _dimension(form.get("width")), _dimension(form.get("height"))
        else:
            content_type = (
                mimetypes.guess_type(filename)[0]
                or file.content_type
                or "application/octet-stream"
            )
            width = height = None

        key = new_key()
        try:
            size = await storage.save(key, file.file, max_bytes)
        except TooLarge as e:
            raise too_large(max_bytes) from e

    attachment = Attachment(
        id=uuid.uuid4(),
        conversation_id=conv.id,
        uploader_id=uploader.id,
        kind=kind,
        filename=filename,
        content_type=content_type[:255],
        size=size,
        width=width,
        height=height,
        storage_key=key,
    )
    session.add(attachment)
    try:
        await session.commit()
    except BaseException:
        await storage.delete([key])
        raise
    return attachment


async def get_accessible(session: AsyncSession, user: User, attachment_id: str) -> Attachment:
    """普通用户只能下载自己会话里的附件，别人的返回 404；管理员都能下载。"""
    try:
        aid = uuid.UUID(attachment_id)
    except ValueError as e:
        raise not_found() from e
    attachment = await session.get(Attachment, aid)
    if attachment is None:
        raise not_found()
    if not user.is_admin:
        conv = await session.get(Conversation, attachment.conversation_id)
        if conv is None or conv.user_id != user.id:
            raise not_found()
    return attachment

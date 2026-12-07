from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Depends, Query, Request, Response
from fastapi.responses import JSONResponse

from app.config import get_settings
from app.deps import CurrentUser, SessionDep
from app.models.chat import ATTACHMENT_IMAGE, Conversation
from app.schemas import (
    AttachmentOut,
    ConversationListOut,
    ConversationOut,
    ConversationSummaryOut,
    MessageOut,
    MessagePage,
    ReadIn,
    SendMessageIn,
)
from app.services import attachments, chat
from app.services.hub import ConnectionHub
from app.services.storage import Storage, get_storage

router = APIRouter()

StorageDep = Annotated[Storage, Depends(get_storage)]


def _hub(request: Request) -> ConnectionHub:
    return request.app.state.hub


async def _conversation_out(session, conv: Conversation, viewer_is_admin: bool) -> ConversationOut:
    return ConversationOut(
        id=str(conv.id),
        user_id=str(conv.user_id),
        unread_count=await chat.unread_count(session, conv, viewer_is_admin),
        last_message_at=conv.last_message_at,
    )


async def push_unread(hub: ConnectionHub, session, conv: Conversation, to_admins: bool) -> None:
    """把某一方最新的未读数推给这一方的所有连接。"""
    count = await chat.unread_count(session, conv, viewer_is_admin=to_admins)
    payload = {"type": "unread.updated", "conversation_id": str(conv.id), "unread_count": count}
    if to_admins:
        await hub.send_to_admins(payload)
    else:
        await hub.send_to_user(conv.user_id, payload)


@router.get("/conversations")
async def list_conversations(
    user: CurrentUser,
    session: SessionDep,
    before: Annotated[datetime | None, Query()] = None,
    limit: Annotated[int | None, Query()] = None,
) -> ConversationListOut:
    """管理员会话列表（M-01）：按最新消息时间从新到旧；普通用户 403。"""
    page = await chat.list_conversations(session, user, before, limit)
    return ConversationListOut(
        conversations=[ConversationSummaryOut.of(s) for s in page.items],
        has_more=page.has_more,
    )


@router.get("/conversations/mine")
async def my_conversation(user: CurrentUser, session: SessionDep) -> ConversationOut:
    conv = await chat.get_or_create_own_conversation(session, user)
    return await _conversation_out(session, conv, viewer_is_admin=False)


@router.get("/conversations/{conversation_id}")
async def get_conversation(
    conversation_id: str, user: CurrentUser, session: SessionDep
) -> ConversationSummaryOut:
    """管理员查单个会话（列表里的一行）；普通用户 403。"""
    return ConversationSummaryOut.of(
        await chat.get_conversation_summary(session, user, conversation_id)
    )


@router.get("/conversations/{conversation_id}/messages")
async def list_messages(
    conversation_id: str,
    user: CurrentUser,
    session: SessionDep,
    before_id: Annotated[int | None, Query(ge=1)] = None,
    limit: Annotated[int | None, Query()] = None,
) -> MessagePage:
    conv = await chat.get_accessible_conversation(session, user, conversation_id)
    page = await chat.list_messages(session, conv, before_id, limit)
    return MessagePage(messages=[MessageOut.of(m) for m in page.messages], has_more=page.has_more)


@router.post("/conversations/{conversation_id}/messages")
async def send_message(
    conversation_id: str,
    body: SendMessageIn,
    request: Request,
    user: CurrentUser,
    session: SessionDep,
) -> JSONResponse:
    conv = await chat.get_accessible_conversation(session, user, conversation_id)
    message, created = await chat.send_message(
        session, user, conv, body.client_msg_id, body.text, body.attachment_id
    )
    out = MessageOut.of(message)
    if created:
        hub = _hub(request)
        event = {"type": "message.created", "message": out.model_dump(mode="json")}
        await hub.send_to_user(conv.user_id, event)
        await hub.send_to_admins(event)
        # 接收方的未读数变了。
        await push_unread(hub, session, conv, to_admins=not user.is_admin)
    return JSONResponse(out.model_dump(mode="json"), status_code=201 if created else 200)


@router.post("/conversations/{conversation_id}/attachments", status_code=201)
async def upload_attachment(
    conversation_id: str,
    request: Request,
    user: CurrentUser,
    session: SessionDep,
    storage: StorageDep,
) -> AttachmentOut:
    """上传图片 / 文件（U-05），multipart 表单：

    - file：文件内容
    - kind：image（聊天里直接显示，只收 JPEG / PNG / GIF / WebP）或 file（任意文件），默认 file
    - width、height：图片的宽高（像素），可选

    返回附件信息；再发一条带 attachment_id 的消息，对方才看得到。
    """
    conv = await chat.get_accessible_conversation(session, user, conversation_id)
    attachment = await attachments.upload(
        request, session, storage, user, conv, get_settings().attachment_max_bytes
    )
    return AttachmentOut.of(attachment)


@router.get("/attachments/{attachment_id}")
async def download_attachment(
    attachment_id: str, user: CurrentUser, session: SessionDep, storage: StorageDep
) -> Response:
    """下载图片 / 文件。普通用户只能下载自己会话里的。内容不会变，App 可以一直缓存。"""
    attachment = await attachments.get_accessible(session, user, attachment_id)
    response = storage.response(
        attachment.storage_key,
        attachment.filename,
        attachment.content_type,
        inline=attachment.kind == ATTACHMENT_IMAGE,
    )
    response.headers["Cache-Control"] = "private, max-age=31536000, immutable"
    response.headers["X-Content-Type-Options"] = "nosniff"
    return response


@router.post("/conversations/{conversation_id}/read", status_code=204)
async def mark_read(
    conversation_id: str,
    body: ReadIn,
    request: Request,
    user: CurrentUser,
    session: SessionDep,
) -> Response:
    conv = await chat.get_accessible_conversation(session, user, conversation_id)
    await chat.mark_read(session, user, conv, body.last_read_message_id)
    # 同步给自己这一方的其他设备。
    await push_unread(_hub(request), session, conv, to_admins=user.is_admin)
    return Response(status_code=204)

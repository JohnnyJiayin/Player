from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Query, Request, Response
from fastapi.responses import JSONResponse

from app.deps import CurrentUser, SessionDep
from app.models.chat import Conversation
from app.schemas import (
    ConversationListOut,
    ConversationOut,
    ConversationSummaryOut,
    MessageOut,
    MessagePage,
    ReadIn,
    SendMessageIn,
)
from app.services import chat
from app.services.hub import ConnectionHub

router = APIRouter()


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
    message, created = await chat.send_message(session, user, conv, body.client_msg_id, body.text)
    out = MessageOut.of(message)
    if created:
        hub = _hub(request)
        event = {"type": "message.created", "message": out.model_dump(mode="json")}
        await hub.send_to_user(conv.user_id, event)
        await hub.send_to_admins(event)
        # 接收方的未读数变了。
        await push_unread(hub, session, conv, to_admins=not user.is_admin)
    return JSONResponse(out.model_dump(mode="json"), status_code=201 if created else 200)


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

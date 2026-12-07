from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response

from app.deps import CurrentUser, SessionDep
from app.schemas import AppleLoginIn, LoginResult, RefreshIn, SmsLoginIn, SmsSendIn, UserOut
from app.services import accounts, apple, sms, tokens
from app.services.hub import ConnectionHub
from app.services.storage import Storage, get_storage

# 和 routers/ws.py 的 CLOSE_UNAUTHORIZED 是同一个关闭码（令牌无效）。
CLOSE_UNAUTHORIZED = 4401

router = APIRouter()


@router.post("/auth/sms/send", status_code=204)
async def sms_send(
    body: SmsSendIn,
    request: Request,
    session: SessionDep,
    sender: Annotated[sms.SmsSender, Depends(sms.get_sms_sender)],
) -> Response:
    ip = request.client.host if request.client else None
    await sms.send_code(session, sender, body.phone, ip)
    return Response(status_code=204)


@router.post("/auth/sms/login")
async def sms_login(body: SmsLoginIn, session: SessionDep) -> LoginResult:
    phone = await sms.verify_code(session, body.phone, body.code)
    user = await accounts.get_or_create_by_phone(session, phone)
    issued = await tokens.issue_tokens(session, user)
    await session.commit()
    return LoginResult.of(user, issued)


@router.post("/auth/apple/login")
async def apple_login(
    body: AppleLoginIn,
    session: SessionDep,
    provider: Annotated[apple.AppleKeyProvider, Depends(apple.get_apple_key_provider)],
) -> LoginResult:
    identity = await apple.verify_identity_token(provider, body.identity_token, body.nonce)
    user = await accounts.get_or_create_by_apple(session, identity.sub, body.display_name)
    issued = await tokens.issue_tokens(session, user)
    await session.commit()
    return LoginResult.of(user, issued)


@router.post("/auth/refresh")
async def refresh(body: RefreshIn, session: SessionDep) -> LoginResult:
    user, issued = await tokens.rotate_refresh_token(session, body.refresh_token)
    return LoginResult.of(user, issued)


@router.post("/auth/logout", status_code=204)
async def logout(body: RefreshIn, session: SessionDep) -> Response:
    await tokens.revoke_refresh_token(session, body.refresh_token)
    return Response(status_code=204)


@router.get("/me")
async def me(user: CurrentUser) -> UserOut:
    return UserOut.of(user)


@router.delete("/me", status_code=204)
async def delete_me(
    user: CurrentUser,
    request: Request,
    session: SessionDep,
    storage: Annotated[Storage, Depends(get_storage)],
) -> Response:
    """注销账号（L-07）：删除账号、会话、消息和图片文件，不可恢复。App 里二次确认后才调用。"""
    deleted = await accounts.delete_account(session, user)
    await storage.delete(deleted.storage_keys)
    hub: ConnectionHub = request.app.state.hub
    # 这个账号在其他手机上的连接也断开；它们的令牌已经失效（账号不存在了）。
    await hub.close_user(deleted.user_id, CLOSE_UNAUTHORIZED)
    if deleted.conversation_id is not None:
        await hub.send_to_admins(
            {"type": "conversation.deleted", "conversation_id": str(deleted.conversation_id)}
        )
    return Response(status_code=204)

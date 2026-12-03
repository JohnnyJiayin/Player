from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response

from app.deps import CurrentUser, SessionDep
from app.schemas import AppleLoginIn, LoginResult, RefreshIn, SmsLoginIn, SmsSendIn, UserOut
from app.services import accounts, apple, sms, tokens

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

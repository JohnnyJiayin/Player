"""命令行工具。

    python -m app.cli create-admin --phone 13800000000 --name 客服
"""

import argparse
import asyncio
import sys

from app.db import dispose_engine, get_sessionmaker
from app.services import accounts, sms


async def _create_admin(phone: str, name: str) -> int:
    if not sms.PHONE_RE.fullmatch(phone):
        print(f"手机号格式不对：{phone}", file=sys.stderr)
        return 2
    name = name.strip()
    if not name or len(name) > accounts.DISPLAY_NAME_MAX:
        print("名字不能为空，最长 64 个字", file=sys.stderr)
        return 2
    try:
        async with get_sessionmaker()() as session:
            user = await accounts.create_admin(session, phone, name)
    except accounts.AdminExistsAsUserError:
        print(f"{phone} 已经是普通用户，不能直接改成管理员", file=sys.stderr)
        return 1
    finally:
        await dispose_engine()
    print(f"管理员已就绪：{user.display_name}（{phone}），id={user.id}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("create-admin", help="创建管理员账号（不开放注册）")
    p.add_argument("--phone", required=True)
    p.add_argument("--name", required=True)
    args = parser.parse_args(argv)
    if args.command == "create-admin":
        return asyncio.run(_create_admin(args.phone, args.name))
    return 2


if __name__ == "__main__":
    raise SystemExit(main())

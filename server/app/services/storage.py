"""附件（聊天里的图片、文件）的存储。

现在只有 LocalStorage：存在服务器磁盘上（Docker 里是一个卷），下载走后端鉴权。
部署位置定了（#3 Q15）以后可以加一个阿里云 OSS 的实现：save 写到 OSS，
response 返回带签名的临时地址的跳转。接口和 App 都不用改。
"""

import asyncio
import os
import shutil
import uuid
from abc import ABC, abstractmethod
from collections.abc import Iterable
from functools import lru_cache
from pathlib import Path
from typing import BinaryIO

from fastapi import Response
from fastapi.responses import FileResponse

from app.config import get_settings
from app.errors import not_found

_CHUNK = 1024 * 1024


class TooLarge(Exception):
    """文件超过了大小上限。"""


class Storage(ABC):
    @abstractmethod
    async def save(self, key: str, source: BinaryIO, max_bytes: int) -> int:
        """把 source 从当前位置读到底存成 key，返回字节数。

        超过 max_bytes 时抛 TooLarge，不留下写了一半的文件。
        """

    @abstractmethod
    async def delete(self, keys: Iterable[str]) -> None:
        """删除文件；不存在的跳过。"""

    @abstractmethod
    def response(self, key: str, filename: str, content_type: str, *, inline: bool) -> Response:
        """下载这个文件的响应。"""


def new_key() -> str:
    """存储里的文件名：和用户上传的文件名无关，猜不到。前两位做子目录，避免一个目录里文件太多。"""
    name = uuid.uuid4().hex
    return f"{name[:2]}/{name}"


class LocalStorage(Storage):
    def __init__(self, root: str | Path) -> None:
        self.root = Path(root).resolve()

    def _path(self, key: str) -> Path:
        path = (self.root / key).resolve()
        if not path.is_relative_to(self.root):
            raise ValueError(f"非法的存储 key：{key}")
        return path

    async def save(self, key: str, source: BinaryIO, max_bytes: int) -> int:
        return await asyncio.to_thread(self._save, self._path(key), source, max_bytes)

    @staticmethod
    def _save(path: Path, source: BinaryIO, max_bytes: int) -> int:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + ".part")
        size = 0
        try:
            with tmp.open("wb") as out:
                while chunk := source.read(_CHUNK):
                    size += len(chunk)
                    if size > max_bytes:
                        raise TooLarge
                    out.write(chunk)
            os.replace(tmp, path)
        except BaseException:
            tmp.unlink(missing_ok=True)
            raise
        return size

    async def delete(self, keys: Iterable[str]) -> None:
        paths = [self._path(k) for k in keys]
        await asyncio.to_thread(lambda: [p.unlink(missing_ok=True) for p in paths])

    def response(self, key: str, filename: str, content_type: str, *, inline: bool) -> Response:
        path = self._path(key)
        if not path.is_file():
            raise not_found()
        return FileResponse(
            path,
            media_type=content_type,
            filename=filename,
            content_disposition_type="inline" if inline else "attachment",
        )

    def clear(self) -> None:
        """测试用：删掉所有文件。"""
        shutil.rmtree(self.root, ignore_errors=True)


@lru_cache
def get_storage() -> Storage:
    return LocalStorage(get_settings().storage_dir)

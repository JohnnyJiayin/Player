"""手写的迁移必须和模型一致：对比数据库实际结构和 SQLAlchemy 模型，不能有差异。"""

from alembic.autogenerate import compare_metadata
from alembic.migration import MigrationContext

from app.db import get_engine
from app.models import Base


async def test_migrations_match_models() -> None:
    def diff(sync_conn):
        ctx = MigrationContext.configure(sync_conn, opts={"compare_type": True})
        return compare_metadata(ctx, Base.metadata)

    async with get_engine().connect() as conn:
        changes = await conn.run_sync(diff)
    assert changes == []

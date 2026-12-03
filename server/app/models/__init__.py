"""数据表。新加的模型要在这里导入，Alembic 才能看到。"""

from app.models.base import Base

__all__ = ["Base"]

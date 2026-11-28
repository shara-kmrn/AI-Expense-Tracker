from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, ForeignKeyConstraint, Index, Numeric, String, func, text
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class Budget(Base):
    __tablename__ = "budgets"
    __table_args__ = (
        ForeignKeyConstraint(
            ["user_id", "category_id"], ["categories.user_id", "categories.id"],
            name="fk_budgets_category_owner", deferrable=True, initially="DEFERRED",
        ),
        CheckConstraint(
            "(scope = 'OVERALL' AND category_id IS NULL) OR (scope = 'CATEGORY' AND category_id IS NOT NULL)",
            name="ck_budgets_scope",
        ),
        CheckConstraint("extract(day FROM month) = 1", name="ck_budgets_month"),
        CheckConstraint("amount > 0 AND amount <= 9999999999999999.99", name="ck_budgets_amount"),
        CheckConstraint("currency = 'LKR'", name="ck_budgets_currency"),
        CheckConstraint("warning_threshold BETWEEN 1 AND 100", name="ck_budgets_warning"),
        CheckConstraint("version > 0", name="ck_budgets_version"),
        Index("uq_budgets_overall", "user_id", "month", unique=True,
              postgresql_where=text("archived_at IS NULL AND category_id IS NULL")),
        Index("uq_budgets_category", "user_id", "month", "category_id", unique=True,
              postgresql_where=text("archived_at IS NULL AND category_id IS NOT NULL")),
        Index("ix_budgets_history", "user_id", "month", "scope", "id"),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    scope: Mapped[str] = mapped_column(String(8))
    category_id: Mapped[UUID | None]
    month: Mapped[date] = mapped_column(Date)
    amount: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    warning_threshold: Mapped[int] = mapped_column(server_default="80")
    version: Mapped[int] = mapped_column(server_default="1")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))

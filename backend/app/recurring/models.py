from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, ForeignKeyConstraint, Index, Numeric, String, UniqueConstraint, func
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class Schedule(Base):
    __tablename__ = "recurring_schedules"
    __table_args__ = (
        UniqueConstraint("user_id", "id", name="uq_recurring_owner"),
        ForeignKeyConstraint(["user_id", "wallet_id"], ["wallets.user_id", "wallets.id"],
                             name="fk_recurring_wallet", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "category_id"], ["categories.user_id", "categories.id"],
                             name="fk_recurring_category", deferrable=True, initially="DEFERRED"),
        CheckConstraint("kind IN ('INCOME','EXPENSE') AND amount > 0 AND currency = 'LKR'", name="ck_recurring_amount"),
        CheckConstraint("frequency IN ('DAILY','WEEKLY','MONTHLY','YEARLY')", name="ck_recurring_frequency"),
        CheckConstraint("status IN ('ACTIVE','PAUSED','CANCELLED','FINISHED') AND version > 0", name="ck_recurring_lifecycle"),
        CheckConstraint("end_date IS NULL OR end_date >= start_date", name="ck_recurring_dates"),
        Index("ix_recurring_due", "user_id", "status", "next_date", "id"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    kind: Mapped[str] = mapped_column(String(7))
    title: Mapped[str] = mapped_column(String(120))
    amount: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    wallet_id: Mapped[UUID]
    category_id: Mapped[UUID]
    note: Mapped[str | None] = mapped_column(String(1000))
    frequency: Mapped[str] = mapped_column(String(7))
    start_date: Mapped[date] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)
    next_date: Mapped[date | None] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(9), server_default="ACTIVE")
    version: Mapped[int] = mapped_column(server_default="1")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class Occurrence(Base):
    __tablename__ = "recurring_occurrences"
    __table_args__ = (
        UniqueConstraint("schedule_id", "occurrence_date", name="uq_recurring_occurrence_date"),
        UniqueConstraint("income_id", name="uq_recurring_income"),
        UniqueConstraint("expense_id", name="uq_recurring_expense"),
        ForeignKeyConstraint(["user_id", "schedule_id"], ["recurring_schedules.user_id", "recurring_schedules.id"],
                             name="fk_recurring_occurrence_schedule", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "income_id"], ["incomes.user_id", "incomes.id"],
                             name="fk_recurring_occurrence_income", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "expense_id"], ["expenses.user_id", "expenses.id"],
                             name="fk_recurring_occurrence_expense", deferrable=True, initially="DEFERRED"),
        CheckConstraint("(income_id IS NULL) <> (expense_id IS NULL)", name="ck_recurring_one_record"),
        Index("ix_recurring_occurrence_history", "user_id", "schedule_id", "occurrence_date"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    schedule_id: Mapped[UUID]
    occurrence_date: Mapped[date] = mapped_column(Date)
    income_id: Mapped[UUID | None]
    expense_id: Mapped[UUID | None]
    processed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class ExecutionReplay(Base):
    __tablename__ = "recurring_replays"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    key: Mapped[UUID] = mapped_column(primary_key=True)
    fingerprint: Mapped[str] = mapped_column(String(64))
    response: Mapped[dict] = mapped_column(JSONB)

from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, ForeignKeyConstraint, Index, Numeric, String, UniqueConstraint, func
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class Bill(Base):
    __tablename__ = "bills"
    __table_args__ = (
        UniqueConstraint("user_id", "id", name="uq_bills_owner"),
        ForeignKeyConstraint(["user_id", "category_id"], ["categories.user_id", "categories.id"],
                             name="fk_bills_category", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "preferred_wallet_id"], ["wallets.user_id", "wallets.id"],
                             name="fk_bills_wallet", deferrable=True, initially="DEFERRED"),
        CheckConstraint("amount > 0 AND currency = 'LKR'", name="ck_bills_amount"),
        CheckConstraint("status IN ('UNPAID','PAID','CANCELLED') AND version > 0", name="ck_bills_state"),
        Index("ix_bills_due", "user_id", "status", "due_date", "id"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    title: Mapped[str] = mapped_column(String(120))
    provider: Mapped[str | None] = mapped_column(String(120))
    description: Mapped[str | None] = mapped_column(String(1000))
    amount: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    due_date: Mapped[date] = mapped_column(Date)
    category_id: Mapped[UUID]
    preferred_wallet_id: Mapped[UUID | None]
    status: Mapped[str] = mapped_column(String(9), server_default="UNPAID")
    version: Mapped[int] = mapped_column(server_default="1")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class Payment(Base):
    __tablename__ = "bill_payments"
    __table_args__ = (
        UniqueConstraint("bill_id", name="uq_bill_payment_bill"),
        UniqueConstraint("expense_id", name="uq_bill_payment_expense"),
        ForeignKeyConstraint(["user_id", "bill_id"], ["bills.user_id", "bills.id"],
                             name="fk_bill_payment_bill", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "wallet_id"], ["wallets.user_id", "wallets.id"],
                             name="fk_bill_payment_wallet", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "expense_id"], ["expenses.user_id", "expenses.id"],
                             name="fk_bill_payment_expense", deferrable=True, initially="DEFERRED"),
        CheckConstraint("amount > 0 AND currency = 'LKR'", name="ck_bill_payment_money"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    bill_id: Mapped[UUID]
    wallet_id: Mapped[UUID]
    expense_id: Mapped[UUID]
    amount: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    payment_date: Mapped[date] = mapped_column(Date)
    note: Mapped[str | None] = mapped_column(String(1000))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class PaymentReplay(Base):
    __tablename__ = "bill_payment_replays"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    key: Mapped[UUID] = mapped_column(primary_key=True)
    fingerprint: Mapped[str] = mapped_column(String(64))
    response: Mapped[dict] = mapped_column(JSONB)

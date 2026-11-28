from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import CheckConstraint, Date, DateTime, ForeignKey, ForeignKeyConstraint, Index, Numeric, String, UniqueConstraint, func
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class Goal(Base):
    __tablename__ = "savings_goals"
    __table_args__ = (
        UniqueConstraint("user_id", "id", name="uq_savings_goal_owner"),
        CheckConstraint("target > 0 AND currency = 'LKR'", name="ck_savings_goal_money"),
        CheckConstraint("version > 0", name="ck_savings_goal_version"),
        Index("ix_savings_goal_history", "user_id", "created_at", "id"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    name: Mapped[str] = mapped_column(String(120))
    description: Mapped[str | None] = mapped_column(String(1000))
    target: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    target_date: Mapped[date | None] = mapped_column(Date)
    icon: Mapped[str] = mapped_column(String(24))
    color: Mapped[str] = mapped_column(String(7))
    version: Mapped[int] = mapped_column(server_default="1")
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), onupdate=func.now())


class Movement(Base):
    __tablename__ = "savings_movements"
    __table_args__ = (
        ForeignKeyConstraint(["user_id", "goal_id"], ["savings_goals.user_id", "savings_goals.id"],
                             name="fk_savings_movement_goal", deferrable=True, initially="DEFERRED"),
        ForeignKeyConstraint(["user_id", "wallet_id"], ["wallets.user_id", "wallets.id"],
                             name="fk_savings_movement_wallet", deferrable=True, initially="DEFERRED"),
        CheckConstraint("kind IN ('CONTRIBUTION', 'RELEASE')", name="ck_savings_movement_kind"),
        CheckConstraint("amount > 0 AND currency = 'LKR'", name="ck_savings_movement_money"),
        Index("ix_savings_movement_history", "user_id", "goal_id", "created_at", "id"),
        Index("ix_savings_movement_position", "user_id", "goal_id", "wallet_id"),
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    goal_id: Mapped[UUID]
    wallet_id: Mapped[UUID]
    kind: Mapped[str] = mapped_column(String(12))
    amount: Mapped[Decimal] = mapped_column(Numeric(18, 2))
    currency: Mapped[str] = mapped_column(String(3), server_default="LKR")
    movement_date: Mapped[date] = mapped_column(Date)
    note: Mapped[str | None] = mapped_column(String(1000))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class SavingsReplay(Base):
    __tablename__ = "savings_replays"
    __table_args__ = (
        CheckConstraint("operation IN ('CONTRIBUTION', 'RELEASE')", name="ck_savings_replay_operation"),
    )
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    operation: Mapped[str] = mapped_column(String(12), primary_key=True)
    key: Mapped[UUID] = mapped_column(primary_key=True)
    fingerprint: Mapped[str] = mapped_column(String(64))
    response: Mapped[dict] = mapped_column(JSONB)

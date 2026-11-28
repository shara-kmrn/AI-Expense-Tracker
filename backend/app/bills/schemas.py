from datetime import date
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, model_validator

from app.auth.schemas import UtcTimestamp
from app.budgets.schemas import Version
from app.incomes.schemas import Amount, CalendarDate, Note, ReceivedDate, Title
from app.wallets.schemas import Currency, Money

BillStatus = Literal["UNPAID", "PAID", "CANCELLED"]
DueStatus = Literal["UPCOMING", "DUE_TODAY", "OVERDUE", "PAID", "CANCELLED"]


class BillCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: Title
    provider: Title | None = None
    description: Note | None = None
    amount: Amount
    due_date: CalendarDate
    category_id: UUID
    preferred_wallet_id: UUID | None = None


class BillUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: Version
    title: Title | None = None
    provider: Title | None = None
    description: Note | None = None
    amount: Amount | None = None
    due_date: CalendarDate | None = None
    category_id: UUID | None = None
    preferred_wallet_id: UUID | None = None

    @model_validator(mode="after")
    def valid_changes(self):
        fields = self.model_dump(exclude_unset=True, exclude={"expected_version"})
        nullable = {"provider", "description", "preferred_wallet_id"}
        if not fields or any(value is None and key not in nullable for key, value in fields.items()):
            raise ValueError("Provide valid bill changes")
        return self


class BillView(BaseModel):
    id: UUID
    title: str
    provider: str | None
    description: str | None
    amount: Money
    currency: Currency
    due_date: date
    category_id: UUID
    preferred_wallet_id: UUID | None
    status: BillStatus
    due_status: DueStatus
    version: int
    created_at: UtcTimestamp
    updated_at: UtcTimestamp


class BillPage(BaseModel):
    items: list[BillView]
    next_offset: int | None


class BillSummary(BaseModel):
    currency: Currency = "LKR"
    outstanding: Money
    upcoming: int
    due_today: int
    overdue: int


class PaymentCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: Version
    wallet_id: UUID
    payment_date: ReceivedDate
    note: Note | None = None


class PaymentView(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    bill_id: UUID
    wallet_id: UUID
    expense_id: UUID
    amount: Money
    currency: Currency
    payment_date: date
    note: str | None
    created_at: UtcTimestamp


class PaymentHistory(BaseModel):
    items: list[PaymentView]

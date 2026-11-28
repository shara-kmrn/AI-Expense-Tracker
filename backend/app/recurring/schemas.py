from datetime import date
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, model_validator

from app.auth.schemas import UtcTimestamp
from app.budgets.schemas import Version
from app.incomes.schemas import Amount, CalendarDate, Note, Title
from app.wallets.schemas import Currency, Money

Kind = Literal["INCOME", "EXPENSE"]
Frequency = Literal["DAILY", "WEEKLY", "MONTHLY", "YEARLY"]
ScheduleStatus = Literal["ACTIVE", "PAUSED", "CANCELLED", "FINISHED"]


class ScheduleCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: Kind
    title: Title
    amount: Amount
    wallet_id: UUID
    category_id: UUID
    note: Note | None = None
    frequency: Frequency
    start_date: CalendarDate
    end_date: CalendarDate | None = None

    @model_validator(mode="after")
    def order_dates(self):
        if self.end_date is not None and self.end_date < self.start_date:
            raise ValueError("End date precedes the start date")
        return self


class ScheduleUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: Version
    title: Title | None = None
    amount: Amount | None = None
    wallet_id: UUID | None = None
    category_id: UUID | None = None
    note: Note | None = None

    @model_validator(mode="after")
    def valid_changes(self):
        changes = self.model_dump(exclude_unset=True, exclude={"expected_version"})
        if not changes or any(v is None and k != "note" for k, v in changes.items()):
            raise ValueError("Provide valid schedule changes")
        return self


class ScheduleView(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    kind: Kind
    title: str
    amount: Money
    currency: Currency
    wallet_id: UUID
    category_id: UUID
    note: str | None
    frequency: Frequency
    start_date: date
    end_date: date | None
    next_date: date | None
    status: ScheduleStatus
    version: int
    created_at: UtcTimestamp
    updated_at: UtcTimestamp


class SchedulePage(BaseModel):
    items: list[ScheduleView]
    next_offset: int | None


class Execute(BaseModel):
    model_config = ConfigDict(extra="forbid")
    occurrence_date: CalendarDate


class OccurrenceView(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    schedule_id: UUID
    occurrence_date: date
    income_id: UUID | None
    expense_id: UUID | None
    processed_at: UtcTimestamp


class OccurrencePage(BaseModel):
    items: list[OccurrenceView]
    next_offset: int | None

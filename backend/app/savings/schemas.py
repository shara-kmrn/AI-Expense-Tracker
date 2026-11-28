from datetime import date
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, model_validator

from app.auth.schemas import UtcTimestamp
from app.budgets.schemas import Version
from app.categories.schemas import Color, Icon
from app.incomes.schemas import Amount, CalendarDate, Note, Title
from app.wallets.schemas import Currency, Money


class GoalCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: Title
    description: Note | None = None
    target: Amount
    target_date: CalendarDate | None = None
    icon: Icon = "wallet"
    color: Color = "#D4AF37"


class GoalUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: Version
    name: Title | None = None
    description: Note | None = None
    target: Amount | None = None
    target_date: CalendarDate | None = None
    icon: Icon | None = None
    color: Color | None = None

    @model_validator(mode="after")
    def validate_changes(self):
        fields = self.model_dump(exclude={"expected_version"}, exclude_unset=True)
        if not fields or any(value is None and field not in {"description", "target_date"} for field, value in fields.items()):
            raise ValueError("Provide valid goal changes")
        return self


class GoalView(BaseModel):
    id: UUID
    name: str
    description: str | None
    target: Money
    allocated: Money
    remaining: Money
    currency: Currency
    target_date: date | None
    icon: str
    color: str
    status: Literal["ACTIVE", "COMPLETED", "ARCHIVED"]
    version: int
    created_at: UtcTimestamp
    updated_at: UtcTimestamp


class GoalPage(BaseModel):
    items: list[GoalView]
    next_offset: int | None


class GoalSummary(BaseModel):
    currency: Currency = "LKR"
    total_reserved: Money
    total_available: Money
    total_wallet_balance: Money


class MovementCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    wallet_id: UUID
    amount: Amount
    note: Note | None = None


class MovementView(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    goal_id: UUID
    wallet_id: UUID
    amount: Money
    kind: Literal["CONTRIBUTION", "RELEASE"]
    currency: Currency
    movement_date: date
    note: str | None
    created_at: UtcTimestamp


class MovementPage(BaseModel):
    items: list[MovementView]
    next_offset: int | None

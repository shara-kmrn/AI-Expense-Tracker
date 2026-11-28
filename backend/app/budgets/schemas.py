from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.auth.schemas import UtcTimestamp
from app.dashboard.schemas import Reference
from app.incomes.schemas import Amount
from app.wallets.schemas import Currency, Money

Scope = Literal["OVERALL", "CATEGORY"]
Status = Literal["WITHIN_LIMIT", "APPROACHING_LIMIT", "LIMIT_REACHED", "EXCEEDED"]
Threshold = Annotated[int, Field(strict=True, ge=1, le=100)]
Version = Annotated[int, Field(strict=True, ge=1, le=2_147_483_647)]
Month = Annotated[str, Field(pattern=r"^[0-9]{4}-(0[1-9]|1[0-2])$")]


class BudgetCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    scope: Scope
    category_id: UUID | None = None
    month: Month
    amount: Amount
    currency: Currency = "LKR"
    warning_threshold: Threshold = 80

    @model_validator(mode="after")
    def match_category(self):
        if (self.scope == "CATEGORY") != (self.category_id is not None):
            raise ValueError("Category must match the budget scope")
        return self


class BudgetUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    expected_version: Version
    amount: Amount | None = None
    warning_threshold: Threshold | None = None

    @model_validator(mode="after")
    def require_changes(self):
        changes = self.model_dump(exclude_unset=True, exclude={"expected_version"})
        if not changes or any(value is None for value in changes.values()):
            raise ValueError("Provide a budget limit or warning threshold")
        return self


class BudgetResponse(BaseModel):
    id: UUID
    scope: Scope
    category: Reference | None
    month: Month
    amount: Money
    currency: Currency
    warning_threshold: Threshold
    version: int
    spent: Money
    remaining: Money
    overspent: Money
    utilization_percent: Money
    status: Status
    archived_at: UtcTimestamp | None
    created_at: UtcTimestamp
    updated_at: UtcTimestamp


class BudgetPage(BaseModel):
    items: list[BudgetResponse]
    next_offset: int | None


class BudgetSummary(BaseModel):
    month: Month
    overall: BudgetResponse | None
    category_budget_count: int

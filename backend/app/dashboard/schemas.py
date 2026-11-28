from datetime import date
from typing import Literal
from uuid import UUID

from pydantic import BaseModel

from app.auth.schemas import UtcTimestamp
from app.wallets.schemas import Currency, Money, WalletType

ActivityType = Literal["INCOME", "EXPENSE", "TRANSFER", "TRANSFER_REVERSAL"]


class Reference(BaseModel):
    id: UUID
    name: str
    icon: str
    color: str
    is_active: bool


class Transaction(BaseModel):
    id: UUID
    type: ActivityType
    title: str
    amount: Money
    currency: Currency
    transaction_date: date
    created_at: UtcTimestamp
    category: Reference | None
    wallet: Reference | None
    source_wallet: Reference | None
    destination_wallet: Reference | None
    note: str | None
    reversal_of_id: UUID | None
    reversal_id: UUID | None
    status: Literal["original", "reversed", "reversal"] | None


class Transactions(BaseModel):
    items: list[Transaction]
    next_offset: int | None


class WalletBalance(BaseModel):
    type: WalletType
    balance: Money


class WalletPreview(Reference, WalletBalance):
    pass


class Overview(BaseModel):
    currency: Currency = "LKR"
    month: str
    period_start: date
    period_end: date
    snapshot_at: UtcTimestamp
    current_total_balance: Money
    reserved_balance: Money
    available_balance: Money
    active_wallet_count: int
    monthly_income: Money
    monthly_expenses: Money
    net_cash_flow: Money
    income_count: int
    expense_count: int
    wallet_breakdown: list[WalletBalance]
    wallets: list[WalletPreview]
    recent_transactions: list[Transaction]


class CashFlowMonth(BaseModel):
    month: str
    income: Money
    expenses: Money
    net_cash_flow: Money


class CashFlow(BaseModel):
    currency: Currency = "LKR"
    months: list[CashFlowMonth]


class CategoryExpense(Reference):
    amount: Money
    count: int


class ExpenseBreakdown(BaseModel):
    currency: Currency = "LKR"
    month: str
    total_expenses: Money
    categories: list[CategoryExpense]

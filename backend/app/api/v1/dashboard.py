from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Query
from sqlalchemy import func, select

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.bills import service as bills
from app.budgets import service as budgets
from app.dashboard import service
from app.dashboard.schemas import ActivityType, CashFlow, ExpenseBreakdown, Overview, Transactions
from app.incomes.schemas import CalendarDate
from app.notifications import unread_count
from app.recurring import service as recurring
from app.savings import service as savings

router = APIRouter(prefix="/dashboard", tags=["dashboard"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]
Month = Annotated[str | None, Query(max_length=7)]


@router.get("/overview")
def overview(owner: Owner, db: Database, month: Month = None) -> Overview:
    return service.overview(db, owner.id, service.month_start(month))


@router.get("/planning")
def planning(owner: Owner, db: Database, month: Month = None):
    selected = service.month_start(month)
    warnings = []
    query = budgets.budget_query(owner.id)
    budget = budgets.Budget
    spent = query.selected_columns.spent
    rows = db.execute(query.where(
        budget.month == selected, budget.archived_at.is_(None), budget.scope == "CATEGORY",
        spent * 100 >= budget.amount * budget.warning_threshold,
    ).order_by(spent.desc(), budget.id).limit(5))
    warnings.extend(budgets.view(*row) for row in rows)
    due = recurring.listing(db, owner.id, status=None, due=True, limit=5, offset=0)
    return {
        "budget": budgets.summary(db, owner.id, selected),
        "budget_warnings": warnings,
        "savings": savings.listing(db, owner.id, False, 5, 0).items,
        "bills": bills.summary(db, owner.id),
        "upcoming_bills": bills.listing(db, owner.id, "UPCOMING", 5, 0).items,
        "due_bills": bills.listing(db, owner.id, "DUE_TODAY", 5, 0).items,
        "overdue_bills": bills.listing(db, owner.id, "OVERDUE", 5, 0).items,
        "due_recurring": due.items,
        "unread_notifications": unread_count(owner, db)["unread_count"],
        "snapshot_at": db.scalar(select(func.statement_timestamp())),
    }


@router.get("/cash-flow")
def cash_flow(owner: Owner, db: Database, month: Month = None,
              months: Annotated[int, Query(ge=1, le=12)] = 6) -> CashFlow:
    return service.cash_flow(db, owner.id, service.month_start(month), months)


@router.get("/expense-breakdown")
def expense_breakdown(owner: Owner, db: Database, month: Month = None) -> ExpenseBreakdown:
    return service.expense_breakdown(db, owner.id, service.month_start(month))


@router.get("/transactions")
def transactions(owner: Owner, db: Database, type: ActivityType | None = None,
                 date_from: CalendarDate | None = None, date_to: CalendarDate | None = None,
                 wallet_id: UUID | None = None, q: Annotated[str | None, Query(max_length=120)] = None,
                 limit: Annotated[int, Query(ge=1, le=100)] = 50,
                 offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0) -> Transactions:
    return service.transactions(db, owner.id, kind=type, date_from=date_from, date_to=date_to,
                                wallet=wallet_id, search=q, limit=limit, offset=offset)

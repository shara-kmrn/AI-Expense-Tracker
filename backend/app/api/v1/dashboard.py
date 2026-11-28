from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Query

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.dashboard import service
from app.dashboard.schemas import ActivityType, CashFlow, ExpenseBreakdown, Overview, Transactions
from app.incomes.schemas import CalendarDate

router = APIRouter(prefix="/dashboard", tags=["dashboard"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]
Month = Annotated[str | None, Query(max_length=7)]


@router.get("/overview")
def overview(owner: Owner, db: Database, month: Month = None) -> Overview:
    return service.overview(db, owner.id, service.month_start(month))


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

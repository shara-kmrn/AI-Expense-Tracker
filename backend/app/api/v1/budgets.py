from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query, Response

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.budgets import service
from app.budgets.schemas import BudgetCreate, BudgetPage, BudgetResponse, BudgetSummary, BudgetUpdate, Month, Scope

router = APIRouter(prefix="/budgets", tags=["budgets"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]


@router.get("")
def list_owned(owner: Owner, db: Database, month: Month | None = None, scope: Scope | None = None,
               category_id: UUID | None = None, archived: bool = False,
               limit: Annotated[int, Query(ge=1, le=100)] = 50,
               offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0) -> BudgetPage:
    return service.listing(db, owner.id, month=service.parse_month(month) if month else None,
                           scope=scope, category_id=category_id, archived=archived, limit=limit, offset=offset)


@router.get("/summary")
def summary(owner: Owner, db: Database, month: Month | None = None) -> BudgetSummary:
    return service.summary(db, owner.id, service.parse_month(month))


@router.get("/{budget_id}")
def detail(budget_id: UUID, owner: Owner, db: Database) -> BudgetResponse:
    return service.get(db, owner.id, budget_id)


@router.post("", status_code=201)
def create(data: BudgetCreate, owner: Owner, db: Database) -> BudgetResponse:
    return service.create(db, owner.id, data)


@router.patch("/{budget_id}")
def edit(budget_id: UUID, data: BudgetUpdate, owner: Owner, db: Database) -> BudgetResponse:
    return service.change(db, owner.id, budget_id, data.expected_version, data)


@router.delete("/{budget_id}", status_code=204)
def archive(budget_id: UUID, owner: Owner, db: Database,
            version: Annotated[int, Header(alias="If-Match", ge=1, le=2_147_483_647)]) -> Response:
    service.change(db, owner.id, budget_id, version)
    return Response(status_code=204)

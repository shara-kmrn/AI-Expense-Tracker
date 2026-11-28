from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query

from app.api.v1.auth import PrivateRoute
from app.api.v1.transfers import Key, _parse_key
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.bills import service
from app.bills.schemas import BillCreate, BillPage, BillSummary, BillUpdate, BillView, DueStatus, PaymentCreate, PaymentHistory, PaymentView
from app.incomes.schemas import CalendarDate

router = APIRouter(prefix="/bills", tags=["bills"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]


@router.get("")
def listing(owner: Owner, db: Database, status: DueStatus | None = None,
            due_from: CalendarDate | None = None, due_to: CalendarDate | None = None,
            q: Annotated[str | None, Query(max_length=120)] = None,
            limit: Annotated[int, Query(ge=1, le=100)] = 50,
            offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0) -> BillPage:
    return service.listing(db, owner.id, status, limit, offset, due_from=due_from, due_to=due_to, search=q)


@router.get("/summary")
def summary(owner: Owner, db: Database) -> BillSummary:
    return service.summary(db, owner.id)


@router.get("/{bill_id}")
def get(bill_id: UUID, owner: Owner, db: Database) -> BillView:
    return service.get(db, owner.id, bill_id)


@router.post("", status_code=201)
def create(data: BillCreate, owner: Owner, db: Database) -> BillView:
    return service.create(db, owner.id, data)


@router.patch("/{bill_id}")
def update(bill_id: UUID, data: BillUpdate, owner: Owner, db: Database) -> BillView:
    return service.change(db, owner.id, bill_id, data.expected_version, data)


@router.post("/{bill_id}/cancel")
def cancel(bill_id: UUID, owner: Owner, db: Database,
           version: Annotated[int, Header(alias="If-Match", ge=1, le=2_147_483_647)]) -> BillView:
    return service.change(db, owner.id, bill_id, version)


@router.post("/{bill_id}/pay", status_code=201)
def pay(bill_id: UUID, data: PaymentCreate, owner: Owner, db: Database, key: Key) -> PaymentView:
    return service.pay(db, owner.id, bill_id, _parse_key(key), data)


@router.get("/{bill_id}/payments")
def payments(bill_id: UUID, owner: Owner, db: Database) -> PaymentHistory:
    return PaymentHistory(items=service.history(db, owner.id, bill_id))

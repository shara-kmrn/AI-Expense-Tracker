from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query

from app.api.v1.auth import PrivateRoute
from app.api.v1.transfers import Key, _parse_key
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.recurring import service
from app.recurring.schemas import Execute, OccurrencePage, OccurrenceView, ScheduleCreate, SchedulePage, ScheduleStatus, ScheduleUpdate, ScheduleView

router = APIRouter(prefix="/recurring-transactions", tags=["recurring"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]
Limit = Annotated[int, Query(ge=1, le=100)]
Offset = Annotated[int, Query(ge=0, le=1_000_000)]
Version = Annotated[int, Header(alias="If-Match", ge=1, le=2_147_483_647)]


@router.get("")
def listing(owner: Owner, db: Database, status: ScheduleStatus | None = None,
            limit: Limit = 50, offset: Offset = 0) -> SchedulePage:
    return service.listing(db, owner.id, status=status, due=False, limit=limit, offset=offset)


@router.get("/due")
def due(owner: Owner, db: Database, limit: Limit = 50, offset: Offset = 0) -> SchedulePage:
    return service.listing(db, owner.id, status=None, due=True, limit=limit, offset=offset)


@router.get("/{schedule_id}")
def get(schedule_id: UUID, owner: Owner, db: Database) -> ScheduleView:
    return service.get(db, owner.id, schedule_id)


@router.post("", status_code=201)
def create(data: ScheduleCreate, owner: Owner, db: Database) -> ScheduleView:
    return service.create(db, owner.id, data)


@router.patch("/{schedule_id}")
def update(schedule_id: UUID, data: ScheduleUpdate, owner: Owner, db: Database) -> ScheduleView:
    return service.change(db, owner.id, schedule_id, data.expected_version, data=data)


@router.get("/{schedule_id}/occurrences")
def history(schedule_id: UUID, owner: Owner, db: Database, limit: Limit = 50, offset: Offset = 0) -> OccurrencePage:
    return service.history(db, owner.id, schedule_id, limit, offset)


@router.post("/{schedule_id}/execute", status_code=201)
def execute(schedule_id: UUID, data: Execute, owner: Owner, db: Database, key: Key) -> OccurrenceView:
    return service.execute(db, owner.id, schedule_id, _parse_key(key), data.occurrence_date)


@router.post("/{schedule_id}/{action}")
def lifecycle(schedule_id: UUID, action: Literal["pause", "resume", "cancel"], owner: Owner, db: Database,
              version: Version) -> ScheduleView:
    return service.change(db, owner.id, schedule_id, version, action=action)

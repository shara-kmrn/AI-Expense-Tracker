from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Query

from app.api.v1.auth import PrivateRoute
from app.api.v1.transfers import Key, _parse_key
from app.auth.dependencies import Database, get_current_user
from app.auth.schemas import UserResponse
from app.savings import service
from app.savings.schemas import GoalCreate, GoalPage, GoalSummary, GoalUpdate, GoalView, MovementCreate, MovementPage, MovementView

router = APIRouter(prefix="/savings-goals", tags=["savings"], route_class=PrivateRoute)
Owner = Annotated[UserResponse, Depends(get_current_user)]
Limit = Annotated[int, Query(ge=1, le=100)]
Offset = Annotated[int, Query(ge=0, le=1_000_000)]


@router.get("")
def listing(owner: Owner, db: Database, archived: bool = False, limit: Limit = 50, offset: Offset = 0) -> GoalPage:
    return service.listing(db, owner.id, archived, limit, offset)


@router.get("/summary")
def summary(owner: Owner, db: Database) -> GoalSummary:
    return service.summary(db, owner.id)


@router.get("/{goal_id}")
def get(goal_id: UUID, owner: Owner, db: Database) -> GoalView:
    return service.get(db, owner.id, goal_id)


@router.post("", status_code=201)
def create(data: GoalCreate, owner: Owner, db: Database) -> GoalView:
    return service.create(db, owner.id, data)


@router.patch("/{goal_id}")
def update(goal_id: UUID, data: GoalUpdate, owner: Owner, db: Database) -> GoalView:
    return service.change(db, owner.id, goal_id, data.expected_version, data)


@router.post("/{goal_id}/archive")
def archive(goal_id: UUID, owner: Owner, db: Database,
            version: Annotated[int, Header(alias="If-Match", ge=1, le=2_147_483_647)]) -> GoalView:
    return service.change(db, owner.id, goal_id, version)


@router.get("/{goal_id}/history")
def history(goal_id: UUID, owner: Owner, db: Database, limit: Limit = 50, offset: Offset = 0) -> MovementPage:
    return service.history(db, owner.id, goal_id, limit, offset)


@router.post("/{goal_id}/contributions", status_code=201)
def contribution(goal_id: UUID, data: MovementCreate, owner: Owner, db: Database, key: Key) -> MovementView:
    return service.move(db, owner.id, goal_id, _parse_key(key), "CONTRIBUTION", data)


@router.post("/{goal_id}/withdrawals", status_code=201)
def withdrawal(goal_id: UUID, data: MovementCreate, owner: Owner, db: Database, key: Key) -> MovementView:
    return service.move(db, owner.id, goal_id, _parse_key(key), "RELEASE", data)

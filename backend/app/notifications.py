from datetime import UTC, date, datetime, timedelta
from decimal import localcontext
from typing import Annotated, Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, Query
from pydantic import BaseModel, ConfigDict
from sqlalchemy import Date, DateTime, ForeignKey, Index, String, UniqueConstraint, func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Mapped, mapped_column

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database
from app.auth.errors import AuthError
from app.bills.models import Bill
from app.budgets import service as budgets
from app.db.base import Base
from app.incomes.schemas import COLOMBO
from app.preferences import Owner, Preferences, UserSettings
from app.recurring import service as recurring
from app.savings import service as savings

AlertType = Literal[
    "BUDGET_WARNING", "BUDGET_LIMIT_REACHED", "BUDGET_EXCEEDED", "BILL_UPCOMING",
    "BILL_DUE", "BILL_OVERDUE", "SAVINGS_MILESTONE", "SAVINGS_COMPLETED",
    "RECURRING_DUE", "RECURRING_OVERDUE",
]
Entity = Literal["BUDGET", "BILL", "SAVINGS_GOAL", "RECURRING_SCHEDULE"]
Severity = Literal["INFO", "WARNING", "CRITICAL"]
router = APIRouter(prefix="/notifications", tags=["notifications"], route_class=PrivateRoute)


class Notification(Base):
    __tablename__ = "financial_notifications"
    __table_args__ = (
        UniqueConstraint("user_id", "event_key", name="uq_notification_owner_event"),
        Index("ix_notification_history", "user_id", "created_at", "id"),
        Index("ix_notification_entity", "user_id", "entity_type", "entity_id"),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    type: Mapped[str] = mapped_column(String(32))
    severity: Mapped[str] = mapped_column(String(8))
    title: Mapped[str] = mapped_column(String(120))
    entity_type: Mapped[str] = mapped_column(String(20))
    entity_id: Mapped[UUID]
    event_key: Mapped[str] = mapped_column(String(160))
    event_date: Mapped[date] = mapped_column(Date)
    read_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


Index("ix_notification_unread", Notification.user_id, Notification.created_at, Notification.id,
      postgresql_where=Notification.read_at.is_(None))


class NotificationView(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    type: AlertType
    severity: Severity
    title: str
    entity_type: Entity
    entity_id: UUID
    event_date: date
    read_at: datetime | None
    created_at: datetime


class NotificationPage(BaseModel):
    items: list[NotificationView]
    next_offset: int | None


def evaluate(db, owner, offset, *, today=None):
    today = today or datetime.now(COLOMBO).date()
    record = db.get(UserSettings, owner)
    preferences = Preferences.model_validate(record) if record is not None else Preferences()
    if not preferences.notifications_enabled:
        return 0, None
    events = []
    page_size = 50
    next_page = False

    def add(kind, severity, title, entity, identifier, event_date, identity):
        events.append(dict(
            id=uuid4(), user_id=owner, type=kind, severity=severity, title=title,
            entity_type=entity, entity_id=identifier, event_date=event_date,
            event_key=f"{kind}:{identifier}:{identity}",
        ))

    if preferences.budget_warning or preferences.budget_overspending:
        page = budgets.listing(db, owner, month=today.replace(day=1), scope=None,
                               category_id=None, archived=False, limit=page_size, offset=offset)
        next_page |= page.next_offset is not None
        rules = {
            "APPROACHING_LIMIT": ("BUDGET_WARNING", "WARNING", "Budget nearing its limit", preferences.budget_warning),
            "LIMIT_REACHED": ("BUDGET_LIMIT_REACHED", "WARNING", "Budget limit reached", preferences.budget_overspending),
            "EXCEEDED": ("BUDGET_EXCEEDED", "CRITICAL", "Budget limit exceeded", preferences.budget_overspending),
        }
        for budget in page.items:
            rule = rules.get(budget.status)
            if rule and rule[3]:
                add(*rule[:3], "BUDGET", budget.id, today, budget.month)

    last_day = today + timedelta(days=preferences.bill_reminder_days)
    if preferences.bill_reminder or preferences.bill_overdue:
        query = select(Bill.id, Bill.due_date).where(Bill.user_id == owner, Bill.status == "UNPAID")
        if preferences.bill_reminder and preferences.bill_overdue:
            query = query.where(Bill.due_date <= last_day)
        elif preferences.bill_reminder:
            query = query.where(Bill.due_date.between(today, last_day))
        else:
            query = query.where(Bill.due_date < today)
        bills = db.execute(query.order_by(Bill.due_date, Bill.id).offset(offset).limit(page_size + 1)).all()
        next_page |= len(bills) > page_size
        for identifier, due in bills[:page_size]:
            if due < today:
                rule = ("BILL_OVERDUE", "CRITICAL", "Overdue bill")
            elif due == today:
                rule = ("BILL_DUE", "WARNING", "Bill due today")
            else:
                rule = ("BILL_UPCOMING", "INFO", "Upcoming bill")
            add(*rule, "BILL", identifier, due, due.isoformat())

    if preferences.savings_milestone:
        page = savings.listing(db, owner, False, page_size, offset)
        next_page |= page.next_offset is not None
        with localcontext() as context:
            context.prec = 64
            for goal in page.items:
                for percent in (25, 50, 75, 100):
                    if goal.allocated * 100 >= goal.target * percent:
                        kind = "SAVINGS_COMPLETED" if percent == 100 else "SAVINGS_MILESTONE"
                        title = "Savings goal reached" if percent == 100 else f"Savings goal reached {percent}%"
                        add(kind, "INFO", title, "SAVINGS_GOAL", goal.id, today, percent)

    if preferences.recurring_reminder:
        page = recurring.listing(db, owner, status=None, due=True, limit=page_size, offset=offset)
        next_page |= page.next_offset is not None
        for schedule in page.items:
            due = schedule.next_date
            rule = ("RECURRING_OVERDUE", "WARNING", "Recurring transaction overdue") if due < today else (
                "RECURRING_DUE", "INFO", "Recurring transaction due")
            add(*rule, "RECURRING_SCHEDULE", schedule.id, due, due.isoformat())

    created = 0
    if events:
        stmt = insert(Notification).values(events).on_conflict_do_nothing(
            index_elements=[Notification.user_id, Notification.event_key]
        ).returning(Notification.id)
        created = len(db.scalars(stmt).all())
    return created, offset + page_size if next_page and offset + page_size <= 1_000_000 else None


@router.get("")
def list_notifications(owner: Owner, db: Database, type: AlertType | None = None,
                       unread: bool | None = None, limit: Annotated[int, Query(ge=1, le=100)] = 50,
                       offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0) -> NotificationPage:
    query = select(Notification).where(Notification.user_id == owner.id)
    if type is not None:
        query = query.where(Notification.type == type)
    if unread is not None:
        query = query.where(Notification.read_at.is_(None) if unread else Notification.read_at.is_not(None))
    rows = db.scalars(query.order_by(Notification.created_at.desc(), Notification.id.desc())
                      .offset(offset).limit(limit + 1)).all()
    return NotificationPage(items=[NotificationView.model_validate(row) for row in rows[:limit]],
                            next_offset=offset + limit if len(rows) > limit and offset + limit <= 1_000_000 else None)


@router.get("/unread-count")
def unread_count(owner: Owner, db: Database) -> dict[str, int]:
    count = db.scalar(select(func.count()).select_from(Notification).where(
        Notification.user_id == owner.id, Notification.read_at.is_(None)))
    return {"unread_count": count}


@router.post("/sync")
def sync(owner: Owner, db: Database, offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0):
    created, next_offset = evaluate(db, owner.id, offset)
    db.commit()
    return {"created_count": created, "next_offset": next_offset}


@router.patch("/{notification_id}/read")
def mark_read(notification_id: UUID, owner: Owner, db: Database) -> NotificationView:
    record = db.scalar(update(Notification).where(
        Notification.user_id == owner.id, Notification.id == notification_id
    ).values(read_at=func.coalesce(Notification.read_at, datetime.now(UTC))).returning(Notification))
    if record is None:
        raise AuthError(404, "Notification not found")
    result = NotificationView.model_validate(record)
    db.commit()
    return result


@router.post("/read-all")
def mark_all_read(owner: Owner, db: Database) -> dict[str, int]:
    result = db.execute(update(Notification).where(
        Notification.user_id == owner.id, Notification.read_at.is_(None)
    ).values(read_at=datetime.now(UTC)))
    db.commit()
    return {"updated_count": result.rowcount}

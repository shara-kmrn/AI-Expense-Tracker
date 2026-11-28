from datetime import datetime
from decimal import Decimal
from types import SimpleNamespace
from uuid import uuid4

from sqlalchemy import select

from app.auth.errors import AuthError
from app.expenses import service as expenses
from app.expenses.schemas import ExpenseCreate
from app.financial import service as financial
from app.incomes import service as incomes
from app.incomes.schemas import COLOMBO, IncomeCreate
from app.recurring.calendar import next_date
from app.recurring.models import ExecutionReplay, Occurrence, Schedule
from app.recurring.schemas import OccurrencePage, OccurrenceView, SchedulePage, ScheduleView


def _schedule(db, owner, identifier, lock=False):
    stmt = select(Schedule).where(Schedule.user_id == owner, Schedule.id == identifier)
    record = db.scalar(stmt.with_for_update() if lock else stmt)
    if record is None:
        raise AuthError(404, "Recurring schedule not found")
    return record


def _page(rows, offset, limit):
    return offset + limit if len(rows) > limit and offset + limit <= 1_000_000 else None


def get(db, owner, identifier):
    return ScheduleView.model_validate(_schedule(db, owner, identifier))


def listing(db, owner, *, status, due, limit, offset):
    query = select(Schedule).where(Schedule.user_id == owner)
    if due:
        query = query.where(Schedule.status == "ACTIVE", Schedule.next_date <= datetime.now(COLOMBO).date())
    elif status is not None:
        query = query.where(Schedule.status == status)
    rows = db.scalars(query.order_by(Schedule.next_date.asc().nulls_last(), Schedule.id)
                      .offset(offset).limit(limit + 1)).all()
    return SchedulePage(items=rows[:limit], next_offset=_page(rows, offset, limit))


def history(db, owner, identifier, limit, offset):
    _schedule(db, owner, identifier)
    rows = db.scalars(select(Occurrence).where(
        Occurrence.user_id == owner, Occurrence.schedule_id == identifier,
    ).order_by(Occurrence.occurrence_date.desc(), Occurrence.id).offset(offset).limit(limit + 1)).all()
    return OccurrencePage(items=rows[:limit], next_offset=_page(rows, offset, limit))


def _validate_choices(db, owner, kind, wallet_id, category_id):
    wallet = financial.lock_wallets(db, owner, {wallet_id})[wallet_id]
    financial.check_wallet(wallet, "LKR", kind.title(), require_active=True)
    financial.lock_category(db, owner, category_id, SimpleNamespace(label=kind.title()), require_active=True)


def _save(db, record):
    db.flush()
    result = ScheduleView.model_validate(record)
    db.commit()
    return result


def create(db, owner, data):
    financial.lock_owner(db, owner, "Recurring schedule")
    _validate_choices(db, owner, data.kind, data.wallet_id, data.category_id)
    record = Schedule(id=uuid4(), user_id=owner, **data.model_dump(exclude={"amount"}),
                      amount=Decimal(data.amount), next_date=data.start_date)
    db.add(record)
    return _save(db, record)


def _check_version(record, expected):
    if record.version != expected or record.version >= 2_147_483_647:
        raise AuthError(409, "Recurring schedule changed or reached its version limit")


def change(db, owner, identifier, version, *, data=None, action=None):
    financial.lock_owner(db, owner, "Recurring schedule")
    record = _schedule(db, owner, identifier, True)
    _check_version(record, version)
    if record.status in {"CANCELLED", "FINISHED"}:
        raise AuthError(409, "Recurring schedule is closed")
    if data is not None:
        if data.wallet_id is not None or data.category_id is not None:
            _validate_choices(db, owner, record.kind, data.wallet_id or record.wallet_id,
                              data.category_id or record.category_id)
        for key, value in data.model_dump(exclude_unset=True, exclude={"expected_version"}).items():
            setattr(record, key, Decimal(value) if key == "amount" else value)
    else:
        states = {"pause": ("ACTIVE", "PAUSED"), "resume": ("PAUSED", "ACTIVE")}
        if action == "cancel":
            record.status, record.next_date = "CANCELLED", None
        else:
            required, destination = states[action]
            if record.status != required:
                raise AuthError(409, "Recurring schedule is already in that state")
            record.status = destination
    record.version += 1
    return _save(db, record)


def execute(db, owner, identifier, key, occurrence_date):
    financial.lock_owner(db, owner, "Recurring schedule")
    identity = {"user_id": owner, "key": key}
    previous = financial.claim_replay(db, ExecutionReplay, identity, {
        "schedule_id": str(identifier), "occurrence_date": occurrence_date.isoformat(),
    })
    if previous is not None:
        return OccurrenceView.model_validate(previous)
    schedule = _schedule(db, owner, identifier, True)
    if schedule.status != "ACTIVE" or schedule.next_date != occurrence_date or occurrence_date > datetime.now(COLOMBO).date():
        raise AuthError(409, "This occurrence is no longer eligible or not yet due")
    _check_version(schedule, schedule.version)
    fields = dict(wallet_id=schedule.wallet_id, category_id=schedule.category_id, currency=schedule.currency,
                  title=schedule.title, amount=format(schedule.amount, ".2f"), note=schedule.note)
    if schedule.kind == "INCOME":
        result = incomes.post_record(db, owner, IncomeCreate(**fields, income_date=occurrence_date.isoformat()))
        link = {"income_id": result.id}
    else:
        result = expenses.post_record(db, owner, ExpenseCreate(**fields, expense_date=occurrence_date.isoformat()))
        link = {"expense_id": result.id}
    occurrence = Occurrence(id=uuid4(), user_id=owner, schedule_id=identifier,
                            occurrence_date=occurrence_date, **link)
    db.add(occurrence)
    following = next_date(schedule.start_date, occurrence_date, schedule.frequency)
    if following is None or (schedule.end_date is not None and following > schedule.end_date):
        schedule.status, schedule.next_date = "FINISHED", None
    else:
        schedule.next_date = following
    schedule.version += 1
    db.flush()
    response = OccurrenceView.model_validate(occurrence)
    financial.persist_replay(db, ExecutionReplay, identity, response)
    db.commit()
    return response

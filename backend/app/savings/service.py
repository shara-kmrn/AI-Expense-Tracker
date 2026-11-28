from datetime import UTC, datetime
from decimal import Decimal
from uuid import uuid4

from sqlalchemy import case, func, select

from app.auth.errors import AuthError
from app.financial import service as financial
from app.incomes.schemas import COLOMBO
from app.savings.models import Goal, Movement, SavingsReplay
from app.savings.schemas import GoalPage, GoalSummary, GoalView, MovementPage, MovementView
from app.wallets.models import Wallet


def _signed():
    return case((Movement.kind == "CONTRIBUTION", Movement.amount), else_=-Movement.amount)


def _total(db, owner, goal_id, wallet_id=None):
    stmt = select(func.coalesce(func.sum(_signed()), 0)).where(
        Movement.user_id == owner, Movement.goal_id == goal_id)
    if wallet_id is not None:
        stmt = stmt.where(Movement.wallet_id == wallet_id)
    return db.scalar(stmt)


def _goal(db, owner, goal_id, *, lock=False):
    stmt = select(Goal).where(Goal.user_id == owner, Goal.id == goal_id)
    item = db.scalar(stmt.with_for_update() if lock else stmt)
    if item is None:
        raise AuthError(404, "Savings goal not found")
    return item


def _view(goal, amount):
    status = "ARCHIVED" if goal.archived_at else "COMPLETED" if amount == goal.target else "ACTIVE"
    return GoalView(
        id=goal.id, name=goal.name, description=goal.description, target=goal.target,
        allocated=amount, remaining=goal.target - amount, currency=goal.currency,
        target_date=goal.target_date, icon=goal.icon, color=goal.color, status=status,
        version=goal.version, created_at=goal.created_at, updated_at=goal.updated_at,
    )


def get(db, owner, goal_id):
    return _view(_goal(db, owner, goal_id), _total(db, owner, goal_id))


def _next(size, limit, offset):
    return offset + limit if size > limit and offset + limit <= 1_000_000 else None


def listing(db, owner, archived, limit, offset):
    total = select(func.coalesce(func.sum(_signed()), 0)).where(
        Movement.user_id == Goal.user_id, Movement.goal_id == Goal.id).correlate(Goal).scalar_subquery()
    rows = db.execute(select(Goal, total).where(
        Goal.user_id == owner, Goal.archived_at.is_not(None) if archived else Goal.archived_at.is_(None),
    ).order_by(Goal.created_at.desc(), Goal.id).offset(offset).limit(limit + 1)).all()
    return GoalPage(items=[_view(*row) for row in rows[:limit]], next_offset=_next(len(rows), limit, offset))


def history(db, owner, goal_id, limit, offset):
    _goal(db, owner, goal_id)
    rows = db.scalars(select(Movement).where(
        Movement.user_id == owner, Movement.goal_id == goal_id,
    ).order_by(Movement.created_at.desc(), Movement.id).offset(offset).limit(limit + 1)).all()
    return MovementPage(items=rows[:limit], next_offset=_next(len(rows), limit, offset))


def summary(db, owner):
    reserved, available, total = db.execute(select(
        func.coalesce(func.sum(Wallet.reserved_balance), 0),
        func.coalesce(func.sum(Wallet.current_balance - Wallet.reserved_balance), 0),
        func.coalesce(func.sum(Wallet.current_balance), 0),
    ).where(Wallet.user_id == owner, Wallet.is_active)).one()
    return GoalSummary(total_reserved=reserved, total_available=available, total_wallet_balance=total)


def create(db, owner, data):
    financial.lock_owner(db, owner, "Savings goal")
    goal = Goal(id=uuid4(), user_id=owner, **data.model_dump(exclude={"target"}), target=Decimal(data.target))
    db.add(goal)
    db.flush()
    result = _view(goal, Decimal(0))
    db.commit()
    return result


def change(db, owner, goal_id, version, data=None):
    financial.lock_owner(db, owner, "Savings goal")
    goal = _goal(db, owner, goal_id, lock=True)
    if goal.archived_at or goal.version != version or version >= 2_147_483_647:
        raise AuthError(409, "Savings goal is archived or has changed")
    total = _total(db, owner, goal_id)
    if data is None:
        if total != 0:
            raise AuthError(409, "Release all reserved funds before archiving this goal")
        goal.archived_at = datetime.now(UTC)
    else:
        changes = data.model_dump(exclude_unset=True, exclude={"expected_version", "target"})
        if data.target is not None:
            target = Decimal(data.target)
            if target < total:
                raise AuthError(409, "Target cannot be below the allocated savings")
            goal.target = target
        for field, value in changes.items():
            setattr(goal, field, value)
    goal.version += 1
    db.flush()
    result = _view(goal, total)
    db.commit()
    return result


def move(db, owner, goal_id, key, kind, data):
    financial.lock_owner(db, owner, "Savings goal")
    identity = {"user_id": owner, "operation": kind, "key": key}
    previous = financial.claim_replay(db, SavingsReplay, identity, {
        **data.model_dump(mode="json"), "goal_id": str(goal_id),
    })
    if previous is not None:
        return MovementView.model_validate(previous)
    goal = _goal(db, owner, goal_id, lock=True)
    if goal.archived_at:
        raise AuthError(409, "Savings goal is archived")
    wallet = financial.lock_wallets(db, owner, {data.wallet_id})[data.wallet_id]
    financial.check_wallet(wallet, "LKR", "Savings", require_active=True)
    amount = Decimal(data.amount)
    if kind == "CONTRIBUTION":
        if amount > wallet.available_balance:
            raise AuthError(409, "Insufficient available wallet balance")
        if amount > goal.target - _total(db, owner, goal_id):
            raise AuthError(409, "Contribution exceeds the remaining savings target")
        wallet.reserved_balance += amount
    else:
        if amount > _total(db, owner, goal_id, wallet.id):
            raise AuthError(409, "Release exceeds this wallet's reservation for the goal")
        wallet.reserved_balance -= amount
    movement = Movement(
        id=uuid4(), user_id=owner, goal_id=goal_id, wallet_id=wallet.id, kind=kind,
        amount=amount, movement_date=datetime.now(COLOMBO).date(), note=data.note,
    )
    db.add(movement)
    db.flush()
    result = MovementView.model_validate(movement)
    financial.persist_replay(db, SavingsReplay, identity, result)
    db.commit()
    return result

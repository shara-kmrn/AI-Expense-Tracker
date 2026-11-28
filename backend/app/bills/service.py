from datetime import datetime
from decimal import Decimal
from types import SimpleNamespace
from uuid import uuid4

from sqlalchemy import case, func, or_, select

from app.auth.errors import AuthError
from app.bills.models import Bill, Payment, PaymentReplay
from app.bills.schemas import BillPage, BillSummary, BillView, PaymentView
from app.expenses import service as expenses
from app.expenses.schemas import ExpenseCreate
from app.financial import service as financial
from app.incomes.schemas import COLOMBO


def _due_status(today):
    return case((Bill.status != "UNPAID", Bill.status), (Bill.due_date < today, "OVERDUE"),
                (Bill.due_date == today, "DUE_TODAY"), else_="UPCOMING")


def _view(record, due_status):
    return BillView.model_validate({**record.__dict__, "due_status": due_status})


def _bill(db, owner, identifier, lock=False):
    stmt = select(Bill).where(Bill.id == identifier, Bill.user_id == owner)
    record = db.scalar(stmt.with_for_update() if lock else stmt)
    if record is None:
        raise AuthError(404, "Bill not found")
    return record


def get(db, owner, identifier):
    row = db.execute(select(Bill, _due_status(datetime.now(COLOMBO).date())).where(
        Bill.user_id == owner, Bill.id == identifier)).one_or_none()
    if row is None:
        raise AuthError(404, "Bill not found")
    return _view(*row)


def listing(db, owner, status, limit, offset, *, due_from=None, due_to=None, search=None):
    if due_from is not None and due_to is not None and due_from > due_to:
        raise AuthError(422, "Start date must precede the end date")
    if search and "\0" in search:
        raise AuthError(422, "Invalid search text")
    due_status = _due_status(datetime.now(COLOMBO).date())
    stmt = select(Bill, due_status).where(Bill.user_id == owner)
    if status is not None:
        stmt = stmt.where(due_status == status)
    if due_from is not None:
        stmt = stmt.where(Bill.due_date >= due_from)
    if due_to is not None:
        stmt = stmt.where(Bill.due_date <= due_to)
    if search and search.strip():
        stmt = stmt.where(or_(*(field.icontains(search.strip(), autoescape=True)
                               for field in (Bill.title, Bill.provider, Bill.description))))
    rows = db.execute(stmt.order_by(Bill.due_date, Bill.id).offset(offset).limit(limit + 1)).all()
    return BillPage(items=[_view(*row) for row in rows[:limit]],
                    next_offset=offset + limit if len(rows) > limit and offset + limit <= 1_000_000 else None)


def summary(db, owner):
    today = datetime.now(COLOMBO).date()
    outstanding, upcoming, due, overdue = db.execute(select(
        func.coalesce(func.sum(Bill.amount), 0), func.count().filter(Bill.due_date > today),
        func.count().filter(Bill.due_date == today), func.count().filter(Bill.due_date < today),
    ).where(Bill.user_id == owner, Bill.status == "UNPAID")).one()
    return BillSummary(outstanding=outstanding, upcoming=upcoming, due_today=due, overdue=overdue)


def history(db, owner, identifier):
    _bill(db, owner, identifier)
    record = db.scalar(select(Payment).where(Payment.user_id == owner, Payment.bill_id == identifier))
    return [] if record is None else [PaymentView.model_validate(record)]


def _choices(db, owner, wallet_id, category_id):
    if wallet_id is not None:
        wallet = financial.lock_wallets(db, owner, {wallet_id})[wallet_id]
        financial.check_wallet(wallet, "LKR", "Bill", require_active=True)
    financial.lock_category(db, owner, category_id, SimpleNamespace(label="Expense"), require_active=True)


def _save(db, owner, record):
    db.flush()
    result = get(db, owner, record.id)
    db.commit()
    return result


def create(db, owner, data):
    financial.lock_owner(db, owner, "Bill")
    _choices(db, owner, data.preferred_wallet_id, data.category_id)
    record = Bill(id=uuid4(), user_id=owner, **data.model_dump(exclude={"amount"}), amount=Decimal(data.amount))
    db.add(record)
    return _save(db, owner, record)


def _payable(record, expected):
    if record.status != "UNPAID":
        raise AuthError(409, "This bill is no longer unpaid")
    if record.version != expected or expected >= 2_147_483_647:
        raise AuthError(409, "Bill changed or reached its version limit")


def change(db, owner, identifier, expected, data=None):
    financial.lock_owner(db, owner, "Bill")
    record = _bill(db, owner, identifier, True)
    _payable(record, expected)
    if data is None:
        record.status = "CANCELLED"
    else:
        changes = data.model_dump(exclude_unset=True, exclude={"expected_version"})
        if set(changes) & {"preferred_wallet_id", "category_id"}:
            _choices(db, owner, changes.get("preferred_wallet_id", record.preferred_wallet_id),
                     changes.get("category_id", record.category_id))
        for name, value in changes.items():
            setattr(record, name, Decimal(value) if name == "amount" else value)
    record.version += 1
    return _save(db, owner, record)


def pay(db, owner, identifier, key, data):
    financial.lock_owner(db, owner, "Bill")
    identity = {"user_id": owner, "key": key}
    previous = financial.claim_replay(db, PaymentReplay, identity, {
        "bill_id": str(identifier), **data.model_dump(mode="json"),
    })
    if previous is not None:
        return PaymentView.model_validate(previous)
    bill = _bill(db, owner, identifier, True)
    _payable(bill, data.expected_version)
    expense = expenses.post_record(db, owner, ExpenseCreate(
        title=bill.title, amount=format(bill.amount, ".2f"), wallet_id=data.wallet_id,
        category_id=bill.category_id, expense_date=data.payment_date.isoformat(), currency=bill.currency, note=data.note,
    ))
    payment = Payment(id=uuid4(), user_id=owner, bill_id=bill.id, wallet_id=data.wallet_id, expense_id=expense.id,
                      amount=bill.amount, payment_date=data.payment_date, note=data.note)
    db.add(payment)
    bill.status = "PAID"
    bill.version += 1
    db.flush()
    response = PaymentView.model_validate(payment)
    financial.persist_replay(db, PaymentReplay, identity, response)
    db.commit()
    return response

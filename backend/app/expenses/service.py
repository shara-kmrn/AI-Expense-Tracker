from sqlalchemy import select

from app.auth.errors import AuthError
from app.bills.models import Payment
from app.financial import service
from app.expenses.models import Expense, ExpenseCreation
from app.expenses.repository import view
from app.expenses.schemas import ExpenseResponse

_OPERATION = service.FinancialOperation("Expense", -1, Expense, ExpenseCreation, ExpenseResponse, view)


def create(db, owner, key, data):
    return service.create(db, owner, key, data, _OPERATION)


def post_record(db, owner, data):
    return service.post_record(db, owner, data, _OPERATION)


def edit(db, owner, record_id, data):
    _guard_payment(db, owner, record_id)
    return service.edit(db, owner, record_id, data, _OPERATION)


def delete(db, owner, record_id, expected):
    _guard_payment(db, owner, record_id)
    service.delete(db, owner, record_id, expected, _OPERATION)


def _guard_payment(db, owner, record_id):
    if db.scalar(select(Payment.id).where(Payment.user_id == owner, Payment.expense_id == record_id)):
        raise AuthError(409, "Bill payment expenses are immutable")

import re
from datetime import date, datetime

from app.auth.errors import AuthError
from app.dashboard import repository
from app.dashboard.schemas import CashFlow, ExpenseBreakdown, Overview, Transactions
from app.incomes.schemas import COLOMBO


def month_start(value, *, today=None):
    today = today or datetime.now(COLOMBO).date()
    current = today.replace(day=1)
    if value is None:
        return current
    if not re.fullmatch(r"[0-9]{4}-(0[1-9]|1[0-2])", value):
        raise AuthError(422, "Use YYYY-MM for the selected month")
    try:
        selected = date.fromisoformat(f"{value}-01")
    except ValueError:
        raise AuthError(422, "Invalid selected month") from None
    if selected > current or selected == date(9999, 12, 1):
        raise AuthError(422, "Select a supported current or historical month")
    return selected


def shift_month(month, delta):
    index = max(0, (month.year - 1) * 12 + month.month - 1 + delta)
    year, offset = divmod(index, 12)
    return date(year + 1, offset + 1, 1)


def overview(db, owner, selected):
    end = shift_month(selected, 1)
    row = db.execute(repository.OVERVIEW, {"owner": owner, "start": selected, "end": end}).mappings().one()
    return Overview(month=selected.isoformat()[:7], period_start=selected, period_end=end, **row)


def cash_flow(db, owner, selected, months):
    rows = db.execute(repository.CASH_FLOW, {
        "owner": owner, "start": shift_month(selected, 1 - months),
        "last": selected, "end": shift_month(selected, 1),
    }).mappings().all()
    return CashFlow(months=rows)


def expense_breakdown(db, owner, selected):
    rows = db.execute(repository.BREAKDOWN, {
        "owner": owner, "start": selected, "end": shift_month(selected, 1),
    }).mappings().all()
    return ExpenseBreakdown(month=selected.isoformat()[:7],
                            total_expenses=rows[0]["total_expenses"] if rows else 0, categories=rows)


def transactions(db, owner, *, date_from, date_to, search, limit, offset, **filters):
    if date_from is not None and date_to is not None and date_from > date_to:
        raise AuthError(422, "Start date must precede the end date")
    if search and "\0" in search:
        raise AuthError(422, "Invalid search text")
    rows = repository.transactions(db, owner, date_from=date_from, date_to=date_to,
                                   search=search.strip() if search else None, limit=limit, offset=offset, **filters)
    next_offset = offset + limit
    return Transactions(items=rows[:limit],
                        next_offset=next_offset if len(rows) > limit and next_offset <= 1_000_000 else None)

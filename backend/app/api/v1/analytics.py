from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal, localcontext
from typing import Literal
from uuid import UUID

from fastapi import APIRouter
from sqlalchemy import text

from app.api.v1.auth import PrivateRoute
from app.auth.dependencies import Database
from app.auth.errors import AuthError
from app.budgets import service as budgets
from app.dashboard.repository import period_records
from app.dashboard.service import shift_month
from app.incomes.schemas import COLOMBO
from app.preferences import Owner
from app.savings import service as savings

router = APIRouter(prefix="/analytics", tags=["analytics"], route_class=PrivateRoute)
Period = Literal["day", "week", "month", "custom"]
Granularity = Literal["day", "week", "month"]
CashKind = Literal["INCOME", "EXPENSE"]
DAY = timedelta(days=1)


@dataclass(frozen=True)
class DateWindow:
    start: date
    end: date
    previous_start: date
    previous_end: date


def date_window(period, start, end, *, today=None):
    today = today or datetime.now(COLOMBO).date()
    if period == "custom":
        if start is None or end is None or not start <= end <= today or (end - start).days >= 366:
            raise AuthError(422, "Select a historical or current range of up to 366 days.")
        width = end - start + DAY
        return DateWindow(start, end + DAY, start - min(width, start - date.min), start)
    if end is not None or (start is not None and start > today):
        raise AuthError(422, "Select a current or historical calendar period.")
    anchor = start or today
    if period == "month":
        start = anchor.replace(day=1)
        full_end = shift_month(start, 1)
        previous = shift_month(start, -1)
        if previous == start:
            return DateWindow(start, min(full_end, today + DAY), start, start)
    elif period == "week":
        start = anchor - timedelta(days=anchor.weekday())
        full_end = start + 7 * DAY
        previous = start - min(7 * DAY, start - date.min)
    else:
        start = anchor
        full_end = start + DAY
        previous = start - min(DAY, start - date.min)
    end = min(full_end, today + DAY)
    previous_end = start if end == full_end else min(start, previous + (end - start))
    return DateWindow(start, end, previous, previous_end)


def cash_records(wallet_id, category_id, transaction_type, *, details=False):
    branches = []
    for kind, table, column in (
        ("INCOME", "incomes", "income_date"), ("EXPENSE", "expenses", "expense_date"),
    ):
        if transaction_type is not None and kind != transaction_type:
            continue
        source = period_records(table, column)
        if wallet_id is not None:
            source += " AND f.wallet_id = :wallet"
        if category_id is not None:
            source += " AND f.category_id = :category"
        detail_columns = ", f.title, f.note, f.created_at, f.id" if details else ""
        branches.append(
            f"SELECT '{kind}' AS kind, f.{column} AS business_date, f.amount, "
            f"f.wallet_id, f.category_id{detail_columns} FROM {source}"
        )
    return " UNION ALL ".join(branches)


def validate_filters(db, owner, wallet_id, category_id, transaction_type):
    if wallet_id is not None and not db.scalar(text(
        "SELECT 1 FROM wallets WHERE user_id = :owner AND id = :wallet"
    ), {"owner": owner, "wallet": wallet_id}):
        raise AuthError(404, "Wallet not found")
    if category_id is not None:
        kind = db.scalar(text(
            "SELECT type FROM categories WHERE user_id = :owner AND id = :category"
        ), {"owner": owner, "category": category_id})
        if kind is None:
            raise AuthError(404, "Category not found")
        if transaction_type is not None and kind != transaction_type:
            raise AuthError(422, "Category and transaction type must match")


def amounts(income=Decimal(0), expenses=Decimal(0)):
    return {"income": f"{income:.2f}", "expenses": f"{expenses:.2f}",
            "net_cash_flow": f"{income - expenses:.2f}"}


def compare(current, previous):
    with localcontext() as ctx:
        ctx.prec = 64
        result = {}
        for key in current:
            before = Decimal(previous[key])
            difference = Decimal(current[key]) - before
            result[key] = {"difference": f"{difference:.2f}", "percent_change":
                           f"{difference * 100 / abs(before):.2f}" if before else None}
        return result


def overview(db, owner, window, granularity, wallet_id=None, category_id=None, transaction_type=None):
    validate_filters(db, owner, wallet_id, category_id, transaction_type)
    records = cash_records(wallet_id, category_id, transaction_type)
    step = {"day": "1 day", "week": "7 days", "month": "1 month"}[granularity]
    rows = db.execute(text(f"""
        WITH records AS ({records}),
        current_records AS (
            SELECT *, date_trunc(:unit, business_date::timestamp)::date AS bucket
            FROM records WHERE business_date >= :period_start
        ),
        groups AS (
            SELECT bucket, kind, wallet_id, category_id, sum(amount) AS amount, count(*) AS count
            FROM current_records GROUP BY GROUPING SETS ((bucket, kind), (wallet_id, kind), (category_id, kind))
        ),
        buckets AS (
            SELECT day::date AS bucket FROM generate_series(
                date_trunc(:unit, CAST(:period_start AS timestamp)),
                CAST(:end AS date) - 1, CAST(:step AS interval)
            ) AS day
        )
        SELECT 'trend' AS section, b.bucket, NULL AS kind, NULL::uuid AS id, NULL AS name,
            coalesce(sum(g.amount) FILTER (WHERE g.kind = 'INCOME'), 0) AS income,
            coalesce(sum(g.amount) FILTER (WHERE g.kind = 'EXPENSE'), 0) AS expenses,
            NULL::bigint AS count, statement_timestamp() AS snapshot_at
        FROM buckets b LEFT JOIN groups g ON b.bucket = g.bucket GROUP BY b.bucket
        UNION ALL
        SELECT 'previous', NULL, NULL, NULL, NULL,
            coalesce(sum(amount) FILTER (WHERE kind = 'INCOME'), 0),
            coalesce(sum(amount) FILTER (WHERE kind = 'EXPENSE'), 0), NULL, statement_timestamp()
        FROM records WHERE business_date < :previous_end
        UNION ALL
        SELECT 'category', NULL, g.kind, c.id, c.name, g.amount, 0, g.count, statement_timestamp()
        FROM groups g JOIN categories c ON c.user_id = :owner AND c.id = g.category_id
        UNION ALL
        SELECT 'wallet', NULL, g.kind, w.id, w.name, g.amount, 0, g.count, statement_timestamp()
        FROM groups g JOIN wallets w ON w.user_id = :owner AND w.id = g.wallet_id
        ORDER BY section, bucket, income DESC, name, id, kind
    """), {"owner": owner, "start": window.previous_start, "end": window.end,
           "period_start": window.start, "previous_end": window.previous_end, "unit": granularity,
           "step": step, "wallet": wallet_id, "category": category_id}).mappings().all()

    with localcontext() as ctx:
        ctx.prec = 64
        income = sum((row.income for row in rows if row.section == "trend"), Decimal(0))
        expenses = sum((row.expenses for row in rows if row.section == "trend"), Decimal(0))
        current = amounts(income, expenses)
        previous = next(amounts(row.income, row.expenses) for row in rows if row.section == "previous")
        result = {
            "currency": "LKR", "start_date": window.start, "end_date": window.end - DAY,
            "previous_start_date": window.previous_start,
            "previous_end_date": window.previous_end - DAY if window.previous_end > window.previous_start else None,
            "snapshot_at": rows[0].snapshot_at, "granularity": granularity,
            "totals": current, "previous_totals": previous, "comparison": compare(current, previous),
            "trend": [{"bucket": row.bucket, **amounts(row.income, row.expenses)}
                      for row in rows if row.section == "trend"],
        }
        for section in ("category", "wallet"):
            result[f"{section}_breakdown"] = [
                {"id": row.id, "name": row.name, "type": row.kind, "amount": f"{row.income:.2f}",
                 "count": row.count, "share_percent":
                     f"{row.income * 100 / (income if row.kind == 'INCOME' else expenses):.2f}"}
                for row in rows if row.section == section
            ]
        return result


@router.get("/overview")
def read_analytics(owner: Owner, db: Database, period: Period = "month",
                   start_date: date | None = None, end_date: date | None = None,
                   granularity: Granularity = "day", wallet_id: UUID | None = None,
                   category_id: UUID | None = None, transaction_type: CashKind | None = None):
    window = date_window(period, start_date, end_date)
    result = overview(db, owner.id, window, granularity, wallet_id, category_id, transaction_type)
    budget_month = (window.end - DAY).replace(day=1)
    result["planning"] = {
        "budget": budgets.summary(db, owner.id, budget_month),
        "category_budgets": budgets.listing(
            db, owner.id, month=budget_month, scope="CATEGORY", category_id=None,
            archived=False, limit=5, offset=0,
        ).items,
        "savings": savings.listing(db, owner.id, False, 5, 0).items,
    }
    return result

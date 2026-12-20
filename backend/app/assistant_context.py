"""Financial facts are computed locally. Model output never enters SQL."""
import re
from datetime import datetime, timedelta
from decimal import Decimal

from sqlalchemy import func, select, text

from app.api.v1.analytics import DAY, date_window, overview
from app.bills.models import Bill
from app.budgets import service as budgets
from app.incomes.schemas import COLOMBO
from app.recurring.models import Schedule
from app.savings import service as savings
from app.wallets.models import Wallet


def requested_amount(question):
    # A partial numeric match can understate a purchase by orders of magnitude.
    if re.search(r"\b(?:hundreds?|thousands?|millions?|billions?|lakhs?|lacs?|crores?|"
                 r"dollars?|euros?|pounds?|yen|cents?)\b|\d\s*(?:k|m|bn|%)(?!\w)",
                 question, re.I):
        return None
    tokens = re.findall(r"[0-9]+(?:[.,][0-9]+)*", question)
    if len(tokens) != 1 or re.search(r"[-−+]\s*\d", question):
        return None
    matches = re.findall(r"(?<![\w.,+\-])(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?(?!\w|[.,]\d)", question)
    if matches != tokens or re.search(r"[$€£¥₹]|\b(?:usd|eur|gbp|inr|jpy|aud|cad|aed|sgd)\b", question, re.I):
        return None
    value = Decimal(matches[0].replace(",", ""))
    return value if 0 < value < 10**16 else None


def affordability(balance, reserved, bills, amount, budget_left):
    available = balance - reserved
    after = available - bills - amount
    lines = [
        f"Active balances {balance:.2f} − savings reservations {reserved:.2f} = {available:.2f} available.",
        f"After overdue and unpaid bills through the next 30 days ({bills:.2f}) "
        f"and your purchase ({amount:.2f}), the balance would be {after:.2f}.",
        "Cash covers this estimate." if after >= 0 else "Cash falls short under these assumptions.",
    ]
    if budget_left is not None:
        lines.append(f"Monthly budget headroom after this purchase alone: {budget_left - amount:.2f}.")
        if amount > budget_left:
            lines.append("The purchase would exceed the overall budget.")
    lines.append("Assumes pooled active wallets. Check individual wallet and category limits. "
                 "Excludes future income and other spending. This is an estimate.")
    return lines


def facts(db, owner, topic, period, question):
    today = datetime.now(COLOMBO).date()
    month = today.replace(day=1)
    horizon = today + timedelta(days=30)
    lines = [f"LKR · as of {today}"]
    if topic == "unsupported":
        return ["I can help with your own recent finances, budgets, bills and savings. Try a suggested question."]
    if topic in {"income", "expenses", "categories", "summary", "comparison"}:
        unit = "week" if period.endswith("week") else "month"
        current = date_window(unit, None, None, today=today)
        window = date_window(unit, current.start - DAY, None, today=today) if period.startswith("last") else current
        kind = "INCOME" if topic == "income" else None if topic == "summary" else "EXPENSE"
        data = overview(db, owner, window, "month", transaction_type=kind)
        totals = data["totals"]
        lines.append(f"{window.start} to {window.end - DAY}")
        if topic in {"income", "summary"}:
            lines.append(f"Income: {totals['income']}")
        if topic != "income":
            lines.append(f"Expenses: {totals['expenses']}")
            prior = data["previous_totals"]["expenses"]
            delta = Decimal(totals["expenses"]) - Decimal(prior)
            lines.append(f"Previous period ({window.previous_start} to {window.previous_end - DAY}): "
                         f"{prior}. Change: {delta:+.2f}.")
            if topic == "comparison" and window.end == today + DAY:
                previous = date_window(unit, window.start - DAY, None, today=today)
                full = overview(db, owner, previous, "month", transaction_type="EXPENSE")
                lines.append(f"Full previous {unit}: {full['totals']['expenses']}.")
            groups = [r for r in data["category_breakdown"] if r["type"] == "EXPENSE"]
            if groups:
                lines.append("Highest spending categories (up to 10)")
                lines.extend(f"{r['name']}: {r['amount']} ({r['share_percent']}%)" for r in groups[:10])
        if topic == "summary":
            lines.append(f"Net cash flow: {totals['net_cash_flow']}")
    if topic in {"wallets", "affordability", "summary"}:
        active = (Wallet.user_id == owner, Wallet.is_active.is_(True))
        balance, reserved = db.execute(select(
            func.coalesce(func.sum(Wallet.current_balance), 0),
            func.coalesce(func.sum(Wallet.reserved_balance), 0),
        ).where(*active)).one()
        if topic != "affordability":
            lines.append(f"Active wallets: {balance:.2f}, reserved: {reserved:.2f}, available: {balance-reserved:.2f}")
        if topic == "wallets":
            lines.append("Up to 10 active wallets")
            for w in db.scalars(select(Wallet).where(*active).order_by(Wallet.name, Wallet.id).limit(10)):
                lines.append(f"{w.name}: {w.current_balance:.2f} ({w.current_balance-w.reserved_balance:.2f} available)")
    if topic in {"budget", "affordability"}:
        overall = budgets.summary(db, owner, month).overall
        rows = budgets.listing(db, owner, month=month, scope="CATEGORY", category_id=None,
                               archived=False, limit=5, offset=0).items
        lines.append("This month · overall and up to 5 category budgets")
        if not overall:
            lines.append("No overall budget set.")
        for b in ([overall] if overall else []) + rows:
            label = b.category.name if b.category else "Overall"
            lines.append(f"{label}: {b.spent} of {b.amount} spent ({b.utilization_percent}%)")
    if topic in {"bills", "affordability"}:
        due = (Bill.user_id == owner, Bill.status == "UNPAID", Bill.due_date <= horizon)
        total = db.scalar(select(func.coalesce(func.sum(Bill.amount), 0)).where(*due))
        if topic == "affordability":
            amount = requested_amount(question)
            if amount is None:
                return ["Please give one positive purchase amount in LKR, for example LKR 5,000."]
            left = overall.amount - overall.spent if overall else None
            lines.extend(affordability(balance, reserved, total, amount, left))
        else:
            lines.append(f"Unpaid through {horizon}, including overdue: {total:.2f} (first 10 shown)")
            for b in db.scalars(select(Bill).where(*due).order_by(Bill.due_date, Bill.id).limit(10)):
                lines.append(f"{b.due_date} · {b.title}: {b.amount:.2f}")
    if topic == "savings":
        goals = savings.listing(db, owner, False, 10, 0).items
        lines.append("Active savings goals (up to 10)" if goals else "No active savings goals.")
        lines.extend(f"{g.name}: {g.allocated:.2f} saved of {g.target:.2f}" for g in goals)
    if topic == "recurring":
        items = db.scalars(select(Schedule).where(
            Schedule.user_id == owner, Schedule.status == "ACTIVE", Schedule.next_date.is_not(None)
        ).order_by(Schedule.next_date, Schedule.id).limit(10)).all()
        lines.append("Next recurring items (up to 10)" if items else "No active recurring items.")
        lines.extend(f"{s.next_date} · {s.kind} · {s.title}: {s.amount:.2f}" for s in items)
    if topic == "recent":
        rows = db.execute(text("""
            SELECT * FROM (
                SELECT income_date AS day, 'Income' AS kind, amount, created_at FROM incomes
                WHERE user_id=:owner AND deleted_at IS NULL
                UNION ALL
                SELECT expense_date, 'Expense', amount, created_at FROM expenses
                WHERE user_id=:owner AND deleted_at IS NULL
            ) activity ORDER BY day DESC, created_at DESC LIMIT 10
        """), {"owner": owner}).all()
        lines.append("Latest income and expenses (up to 10)" if rows else "No recorded income or expenses.")
        lines.extend(f"{r.day} · {r.kind}: {r.amount:.2f}" for r in rows)
    return lines

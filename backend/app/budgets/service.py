from datetime import UTC, date, datetime
from decimal import Decimal, ROUND_DOWN, localcontext
from uuid import uuid4

from sqlalchemy import and_, case, func, or_, select, text
from sqlalchemy.exc import IntegrityError

from app.auth.errors import AuthError
from app.budgets.models import Budget
from app.budgets.schemas import BudgetPage, BudgetResponse, BudgetSummary
from app.categories.models import Category
from app.dashboard.schemas import Reference
from app.expenses.models import Expense
from app.financial.service import lock_owner
from app.incomes.schemas import COLOMBO


def parse_month(value):
    if value is None:
        return datetime.now(COLOMBO).date().replace(day=1)
    try:
        month = date.fromisoformat(f"{value}-01")
        if month == date.max.replace(day=1):
            raise ValueError
    except ValueError:
        raise AuthError(422, "Invalid budget month") from None
    return month


def budget_query(owner):
    spent = select(func.coalesce(func.sum(Expense.amount), 0)).where(
        Expense.user_id == Budget.user_id, Expense.deleted_at.is_(None),
        Expense.expense_date >= Budget.month,
        Expense.expense_date < Budget.month + text("interval '1 month'"),
        or_(Budget.category_id.is_(None), Expense.category_id == Budget.category_id),
    ).correlate(Budget).scalar_subquery()
    return select(Budget, Category, spent.label("spent")).outerjoin(
        Category, and_(Category.id == Budget.category_id, Category.user_id == Budget.user_id),
    ).where(Budget.user_id == owner)


def view(budget, category, spent):
    with localcontext() as ctx:
        ctx.prec = max(32, len(spent.as_tuple().digits) + 10)
        difference = budget.amount - spent
        percent = (spent * 100 / budget.amount).quantize(Decimal("0.01"), rounding=ROUND_DOWN)
        if difference < 0:
            status = "EXCEEDED"
        elif difference == 0:
            status = "LIMIT_REACHED"
        elif spent * 100 >= budget.amount * budget.warning_threshold:
            status = "APPROACHING_LIMIT"
        else:
            status = "WITHIN_LIMIT"
    return BudgetResponse(
        id=budget.id, scope=budget.scope, month=budget.month.isoformat()[:7],
        category=Reference.model_validate(category, from_attributes=True) if category else None,
        amount=budget.amount, currency=budget.currency, warning_threshold=budget.warning_threshold,
        version=budget.version, spent=spent, remaining=max(difference, 0),
        overspent=max(-difference, 0), utilization_percent=percent, status=status,
        archived_at=budget.archived_at, created_at=budget.created_at, updated_at=budget.updated_at,
    )


def get(db, owner, budget_id):
    row = db.execute(budget_query(owner).where(Budget.id == budget_id)).one_or_none()
    if row is None:
        raise AuthError(404, "Budget not found")
    return view(*row)


def listing(db, owner, *, month, scope, category_id, archived, limit, offset):
    stmt = budget_query(owner).where(Budget.archived_at.is_not(None) if archived else Budget.archived_at.is_(None))
    for column, value in ((Budget.month, month), (Budget.scope, scope), (Budget.category_id, category_id)):
        if value is not None:
            stmt = stmt.where(column == value)
    rows = db.execute(stmt.order_by(Budget.month.desc(), Budget.scope.desc(), Budget.id)
                      .offset(offset).limit(limit + 1)).all()
    next_offset = offset + limit
    return BudgetPage(items=[view(*row) for row in rows[:limit]],
                      next_offset=next_offset if len(rows) > limit and next_offset <= 1_000_000 else None)


def summary(db, owner, month):
    active = and_(Budget.user_id == owner, Budget.month == month, Budget.archived_at.is_(None))
    count = select(func.count()).select_from(Budget).where(active, Budget.scope == "CATEGORY").scalar_subquery()
    overall_id = select(Budget.id).where(active, Budget.scope == "OVERALL").scalar_subquery()
    # Fetch the count even when this month has no overall budget.
    row = db.execute(select(count, overall_id)).one()
    return BudgetSummary(month=month.isoformat()[:7], category_budget_count=row[0],
                         overall=get(db, owner, row[1]) if row[1] else None)


def create(db, owner, data):
    month = parse_month(data.month)
    lock_owner(db, owner, "Budget")
    if data.category_id is not None:
        category = db.scalar(select(Category).where(
            Category.id == data.category_id, Category.user_id == owner,
        ).with_for_update(read=True))
        if category is None:
            raise AuthError(404, "Category not found")
        if category.type != "EXPENSE" or not category.is_active:
            raise AuthError(409, "Select an active expense category")
    budget = Budget(id=uuid4(), user_id=owner,
                    **data.model_dump(exclude={"month", "amount"}), month=month, amount=Decimal(data.amount))
    db.add(budget)
    try:
        db.flush()
    except IntegrityError as error:
        if getattr(getattr(error.orig, "diag", None), "constraint_name", None) not in {
            "uq_budgets_overall", "uq_budgets_category",
        }:
            raise
        raise AuthError(409, "An active budget already exists for this month and scope") from None
    result = get(db, owner, budget.id)
    db.commit()
    return result


def change(db, owner, budget_id, version, data=None):
    lock_owner(db, owner, "Budget")
    budget = db.scalar(select(Budget).where(
        Budget.id == budget_id, Budget.user_id == owner,
    ).with_for_update())
    if budget is None:
        raise AuthError(404, "Budget not found")
    if budget.archived_at is not None:
        raise AuthError(409, "Budget is archived")
    if budget.version != version or version >= 2_147_483_647:
        raise AuthError(409, "Budget changed or reached its version limit")
    if data is None:
        budget.archived_at = datetime.now(UTC)
    else:
        if data.amount is not None:
            budget.amount = Decimal(data.amount)
        if data.warning_threshold is not None:
            budget.warning_threshold = data.warning_threshold
    budget.version += 1
    db.flush()
    result = get(db, owner, budget.id) if data is not None else None
    db.commit()
    return result

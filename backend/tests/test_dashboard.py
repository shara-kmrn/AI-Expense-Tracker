from datetime import date, datetime, timedelta, timezone
from logging import LogRecord
from uuid import UUID, uuid4

import pytest
from sqlalchemy import event, text, update
from sqlalchemy.orm import Session

from app.auth.models import RefreshSession
from app.auth.tokens import digest_token
from app.dashboard import repository, service
from app.dashboard.access_log import dashboard_access_filter
from app.financial.reconciliation import wallet_discrepancies
from app.incomes import service as income_service
from app.incomes.schemas import IncomeCreate
from test_authentication import account, assert_unauthorized, bearer, context, login, register
from test_expenses import post as expense_post, remove
from test_incomes import post as income_post
from test_transfers import post as transfer_post, reverse, setup
from test_wallets import create as create_wallet

BASE = "/api/v1/dashboard"
MONTH = "2024-02"


def get(client, owner, path="overview", **params):
    response = client.get(f"{BASE}/{path}", headers=owner, params=params)
    assert response.status_code == 200, path
    assert response.headers["cache-control"] == "no-store"
    return response.json()


def test_dashboard_authenticated_financial_workflow(context):
    client, app, engine, _ = context
    foreign = account(context, "empty")
    assert register(client, foreign).status_code == 201
    other = bearer(login(client, foreign).json()["access_token"])
    empty = get(client, other, month=MONTH)
    assert (empty["current_total_balance"], empty["net_cash_flow"], empty["wallets"]) == ("0.00", "0.00", [])
    assert empty["wallet_breakdown"] == empty["recent_transactions"] == []
    assert get(client, other, "expense-breakdown", month=MONTH)["categories"] == []

    owner_account, owner, income, expense, draft, _ = setup(context, "dashboard", "100.01", "19.99")
    wallet = draft["source_wallet_id"]
    for i in range(4):
        assert create_wallet(client, owner, name=f"Extra {i}", opening_balance="1.00").status_code == 201
    initial = get(client, owner, month=MONTH)
    assert initial["current_total_balance"] == "124.00"
    assert initial["active_wallet_count"] == 7
    assert len(initial["wallets"]) == 5 and initial["monthly_income"] == "0.00"
    assert {x["type"]: x["balance"] for x in initial["wallet_breakdown"]} == {
        "CASH": "104.01", "BANK": "19.99", "DIGITAL": "0.00",
    }

    added_income = income_post(client, owner, {**income, "amount": "10.03"}).json()
    categories = client.get("/api/v1/categories", headers=owner, params={"type": "EXPENSE"}).json()["items"]
    food = expense_post(client, owner, {**expense, "amount": "12.01"}).json()
    expense_post(client, owner, {**expense, "category_id": categories[1]["id"], "amount": "3.02",
                                 "expense_date": "2024-02-01", "title": "Second expense"})
    march = expense_post(client, owner, {**expense, "amount": "0.01", "expense_date": "2024-03-01"}).json()
    before = get(client, owner, month=MONTH)
    assert (before["monthly_income"], before["monthly_expenses"], before["net_cash_flow"]) == ("10.03", "15.03", "-5.00")
    assert before["period_end"] == "2024-03-01"
    assert before["snapshot_at"].endswith("Z")
    assert (before["income_count"], before["expense_count"]) == (1, 2)
    trend = get(client, owner, "cash-flow", month="2024-03")["months"]
    assert [row["month"] for row in trend] == ["2023-10", "2023-11", "2023-12", "2024-01", MONTH, "2024-03"]
    assert [row["net_cash_flow"] for row in trend] == ["0.00"] * 4 + ["-5.00", "-0.01"]
    breakdown = get(client, owner, "expense-breakdown", month=MONTH)
    assert breakdown["total_expenses"] == before["monthly_expenses"]
    assert [(row["amount"], row["count"]) for row in breakdown["categories"]] == [("12.01", 1), ("3.02", 1)]

    original = transfer_post(client, owner, draft).json()
    reversal = reverse(client, owner, original["id"]).json()
    after = get(client, owner, month=MONTH)
    for field in ("current_total_balance", "monthly_income", "monthly_expenses", "net_cash_flow"):
        assert after[field] == before[field]
    assert get(client, owner, "cash-flow", month="2024-03")["months"] == trend
    assert [(i["type"], i["id"]) for i in after["recent_transactions"]] == [
        (i["type"], i["id"]) for i in get(client, owner, "transactions", limit=5)["items"]
    ]
    page = get(client, owner, "transactions", limit=4)
    full = page["items"] + get(client, owner, "transactions", limit=4, offset=page["next_offset"])["items"]
    assert len({(i["type"], i["id"]) for i in full}) == len(full) == 6
    assert full == get(client, owner, "transactions")["items"]
    transfers = {row["type"]: row for row in full if row["type"].startswith("TRANSFER")}
    assert transfers["TRANSFER"]["reversal_id"] == reversal["id"]
    assert transfers["TRANSFER"]["status"] == "reversed"
    assert transfers["TRANSFER_REVERSAL"]["reversal_of_id"] == original["id"]
    for wallet_id in (wallet, draft["destination_wallet_id"]):
        rows = get(client, owner, "transactions", wallet_id=wallet_id, type="TRANSFER")["items"]
        assert [row["id"] for row in rows] == [original["id"]]
    matches = get(client, owner, "transactions", q="100%", type="EXPENSE",
                  date_from="2024-02-29", date_to="2024-02-29")["items"]
    assert [row["id"] for row in matches] == [food["id"]]
    assert get(client, other, "transactions", wallet_id=wallet, user_id=added_income["id"])["items"] == []
    assert get(client, other, month=MONTH)["monthly_income"] == "0.00"
    assert get(client, other, "cash-flow", month=MONTH)["months"][-1]["income"] == "0.00"
    assert get(client, other, "expense-breakdown", month=MONTH)["total_expenses"] == "0.00"

    income_path = f"/api/v1/incomes/{added_income['id']}"
    food_path = f"/api/v1/expenses/{food['id']}"
    assert client.patch(income_path, headers=owner, json={"amount": "25.03", "expected_version": 1}).status_code == 200
    assert client.patch(food_path, headers=owner, json={"amount": "2.01", "expected_version": 1}).status_code == 200
    assert remove(client, owner, food_path, 2).status_code == 204
    assert remove(client, owner, f"/api/v1/expenses/{march['id']}", 1).status_code == 204
    historical = get(client, owner, month=MONTH)
    selected_march = get(client, owner, month="2024-03")
    assert historical["net_cash_flow"] == "22.01"
    assert selected_march["current_total_balance"] == historical["current_total_balance"]
    assert selected_march["net_cash_flow"] == "0.00"
    assert food["id"] not in {row["id"] for row in get(client, owner, "transactions")["items"]}

    with engine.connect() as connection:
        owner_id = UUID(client.get("/api/v1/users/me", headers=owner).json()["id"])
        plan = connection.execute(text(f"EXPLAIN (FORMAT JSON) {repository.OVERVIEW.text}"),
                                  {"owner": owner_id, "start": date(2024, 2, 1), "end": date(2024, 3, 1)}).scalar()
        assert plan[0]["Plan"]["Plan Rows"] == 1
        assert wallet_discrepancies(connection) == 0
    deleted = client.request("DELETE", "/api/v1/users/me", headers=owner,
                             json={"current_password": owner_account["password"]})
    assert deleted.status_code == 204
    for endpoint in ("overview", "cash-flow", "expense-breakdown", "transactions"):
        assert_unauthorized(client.get(f"{BASE}/{endpoint}", headers=owner))
    assert client.post("/api/v1/auth/logout", headers=other).status_code == 204
    for endpoint in ("overview", "cash-flow", "expense-breakdown", "transactions"):
        assert_unauthorized(client.get(f"{BASE}/{endpoint}", headers=other))


def test_dashboard_precision_and_bounded_read_statements(context):
    client, app, _, _ = context
    _, owner, income, _, draft, _ = setup(context, "exact", "0", "0")
    maximum = "9999999999999999.99"
    for wallet_id in (draft["source_wallet_id"], draft["destination_wallet_id"]):
        assert income_post(client, owner, {**income, "wallet_id": wallet_id, "amount": maximum}).status_code == 201
    count = []
    engine = app.state.session_factory.kw["bind"]

    def capture(_conn, _cursor, statement, _params, _context, _many):
        if "statement_timestamp()" in statement:
            count.append(statement)

    event.listen(engine, "before_cursor_execute", capture)
    try:
        overview = get(client, owner, month=MONTH)
    finally:
        event.remove(engine, "before_cursor_execute", capture)
    assert overview["current_total_balance"] == "19999999999999999.98"
    assert overview["monthly_income"] == overview["net_cash_flow"] == "19999999999999999.98"
    assert len(count) == 1
    assert "LIMIT 5" in count[0] and count[0].lstrip().startswith("WITH")


@pytest.mark.parametrize("value", ["2024-2", "0000-01", "2024-00", "2024-13", "9999-12"])
def test_invalid_period(value):
    from app.auth.errors import AuthError

    with pytest.raises(AuthError):
        service.month_start(value, today=date(2024, 3, 1))


def test_month_boundaries_use_colombo_calendar(monkeypatch):
    class Frozen(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2024, 12, 31, 19, tzinfo=timezone.utc).astimezone(tz)

    monkeypatch.setattr(service, "datetime", Frozen)
    assert service.month_start(None) == date(2025, 1, 1)
    assert service.shift_month(date(2024, 12, 1), 1) == date(2025, 1, 1)
    assert service.shift_month(date(2024, 2, 1), 1) == date(2024, 3, 1)


def test_archived_wallet_and_category_remain_in_historical_activity(context):
    client, _, _, _ = context
    _, owner, income, expense, _, _ = setup(context, "archival", "0")
    created = client.post("/api/v1/categories", headers=owner, json={
        "type": "EXPENSE", "name": "Historical spending", "icon": "wallet", "color": "#D4AF37",
    })
    assert created.status_code == 201
    category_id = created.json()["id"]
    assert income_post(client, owner, {**income, "amount": "9.01"}).status_code == 201
    assert expense_post(client, owner, {**expense, "category_id": category_id, "amount": "9.01"}).status_code == 201
    archived_category = client.delete(f"/api/v1/categories/{category_id}", headers=owner)
    archived_wallet = client.delete(f"/api/v1/wallets/{income['wallet_id']}", headers=owner)
    assert archived_category.status_code == archived_wallet.status_code == 204
    overview = get(client, owner, month=MONTH)
    assert overview["active_wallet_count"] == 2
    assert overview["monthly_income"] == overview["monthly_expenses"] == "9.01"
    assert overview["net_cash_flow"] == "0.00"
    [category] = get(client, owner, "expense-breakdown", month=MONTH)["categories"]
    [expense_row] = get(client, owner, "transactions", type="EXPENSE")["items"]
    assert category["id"] == expense_row["category"]["id"] == category_id
    assert not category["is_active"] and not expense_row["wallet"]["is_active"]


def test_dashboard_access_log_strips_query_and_preserves_request_path():
    record = LogRecord("uvicorn.access", 20, "", 0, '%s - "%s %s HTTP/%s" %d',
                       ("localhost", "GET", "/api/v1/dashboard/transactions?q=synthetic", "1.1", 200), None)
    assert dashboard_access_filter.filter(record)
    assert "/api/v1/dashboard/transactions HTTP/1.1" in record.getMessage()
    assert "synthetic" not in record.getMessage()
    bills = LogRecord("uvicorn.access", 20, "", 0, '%s - "%s %s HTTP/%s" %d',
                      ("localhost", "GET", "/api/v1/bills?q=synthetic", "1.1", 200), None)
    assert dashboard_access_filter.filter(bills)
    assert "/api/v1/bills HTTP/1.1" in bills.getMessage()
    assert "synthetic" not in bills.getMessage()


def test_bearer_headers_retain_transport_value_and_redact_diagnostics():
    from _pytest._io.saferepr import saferepr

    marker = "synthetic-test-only"
    headers = bearer(marker)
    assert headers.get("Authorization") == f"Bearer {marker}"
    assert saferepr(headers) == "{'Authorization': '[redacted]'}"


def test_overview_keeps_one_snapshot_when_income_commits_during_request(context):
    client, app, writer, _ = context
    _, owner, income, _, _, _ = setup(context, "snapshot", "15.00")
    owner_id = UUID(client.get("/api/v1/users/me", headers=owner).json()["id"])
    reader = app.state.session_factory.kw["bind"]
    commits = []

    def commit_after_snapshot(_conn, _cursor, statement, _params, _context, _many):
        if "statement_timestamp()" in statement:
            with Session(writer) as db:
                income_service.create(db, owner_id, uuid4(), IncomeCreate.model_validate({**income, "amount": "5.01"}))
            commits.append(True)

    event.listen(reader, "after_cursor_execute", commit_after_snapshot)
    try:
        old = get(client, owner, month=MONTH)
    finally:
        event.remove(reader, "after_cursor_execute", commit_after_snapshot)
    current = get(client, owner, month=MONTH)
    assert commits == [True]
    assert (old["current_total_balance"], old["monthly_income"], old["recent_transactions"]) == ("15.00", "0.00", [])
    assert (current["current_total_balance"], current["monthly_income"]) == ("20.01", "5.01")
    assert len(current["recent_transactions"]) == 1


def test_dashboard_endpoints_reject_unauthenticated_expired_and_invalid_requests(context):
    client, _, engine, _ = context
    data = account(context, "expired")
    assert register(client, data).status_code == 201
    tokens = login(client, data).json()
    owner = bearer(tokens["access_token"])
    for endpoint in ("overview", "cash-flow", "expense-breakdown", "transactions"):
        assert_unauthorized(client.get(f"{BASE}/{endpoint}"))
    for route in ("overview?month=9999-01", "cash-flow?months=13", "transactions?limit=101",
                  "transactions?date_from=2024-03-01&date_to=2024-02-29"):
        response = client.get(f"{BASE}/{route}", headers=owner)
        assert response.status_code == 422 and response.headers["cache-control"] == "no-store"
    with engine.begin() as conn:
        conn.execute(update(RefreshSession).where(
            RefreshSession.token_digest == digest_token(tokens["refresh_token"])
        ).values(expires_at=datetime.now(timezone.utc) - timedelta(seconds=1)))
    for endpoint in ("overview", "cash-flow", "expense-breakdown", "transactions"):
        assert_unauthorized(client.get(f"{BASE}/{endpoint}", headers=owner))

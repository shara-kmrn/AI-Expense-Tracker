import csv
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from io import BytesIO, StringIO
from types import SimpleNamespace
from uuid import uuid4

from sqlalchemy import text
from pypdf import PdfReader

from app.api.v1 import reports
from app.api.v1.analytics import date_window
from app.api.v1.reports import ROW_LIMITS, render_pdf, spreadsheet_text
from app.financial.reconciliation import planning_discrepancies, reservation_discrepancies, wallet_discrepancies
from app.incomes.schemas import COLOMBO
from test_authentication import PASSWORD, context
from test_expenses import post as expense_post, race
from test_incomes import post as income_post
from test_settings import make_owner
from test_transfers import post as transfer_post, setup


def test_calendar_and_formula_boundaries():
    month = date_window("month", date(2024, 2, 1), None, today=date(2024, 2, 29))
    assert (month.end, month.previous_start, month.previous_end) == (
        date(2024, 3, 1), date(2024, 1, 1), date(2024, 2, 1),
    )
    week = date_window("week", date(2024, 1, 1), None, today=date(2024, 1, 2))
    assert (week.start, week.end, week.previous_start, week.previous_end) == (
        date(2024, 1, 1), date(2024, 1, 3), date(2023, 12, 25), date(2023, 12, 27),
    )
    for value in ("=A1", " \t+1", "\ntext", "\u200b@SUM(A1)", "＝1", " -2"):
        assert spreadsheet_text(value) == "'" + value
    assert spreadsheet_text('Text, "quoted"\nmore') == 'Text, "quoted"\nmore'


def test_analytics_and_reports_share_cash_flow(context, monkeypatch):
    client, _, engine, _ = context
    _, owner, income, expense, transfer, _ = setup(context, "reporting", "100.00", "10.00")
    _, other = make_owner(context, "reporting_other")
    assert income_post(client, owner, {**income, "amount": "4.01"}).status_code == 201
    note = 'Line one, "quoted"\nLine two'
    assert expense_post(client, owner, {**expense, "amount": "6.04", "note": note}).status_code == 201
    assert transfer_post(client, owner, transfer).status_code == 201
    params = {"start_date": "2024-02-01", "end_date": "2024-02-29"}
    analytics = client.get("/api/v1/analytics/overview", headers=owner, params={
        **params, "period": "custom", "granularity": "week",
    })
    assert analytics.status_code == 200
    result = analytics.json()
    assert result["totals"] == {"income": "4.01", "expenses": "6.04", "net_cash_flow": "-2.03"}
    assert len(result["trend"]) == 5
    assert result["trend"][0]["bucket"] == "2024-01-29"
    assert result["comparison"]["income"]["percent_change"] is None
    assert {row["type"] for row in result["category_breakdown"]} == {"INCOME", "EXPENSE"}
    for kind, path in (
        ("csv", "/api/v1/reports/transactions/csv"), ("pdf", "/api/v1/reports/financial-summary/pdf"),
    ):
        assert client.get(path, params=params).status_code == 401
        assert client.get(path, headers=other, params={
            **params, "wallet_id": transfer["source_wallet_id"],
        }).status_code == 404
        response = client.get(path, headers=owner, params=params)
        assert response.status_code == 200
        assert response.headers["cache-control"] == "no-store"
        assert response.headers["content-disposition"].endswith(f'.{kind}"')
        if kind == "pdf":
            assert response.content.startswith(b"%PDF-")
            assert response.content.rstrip().endswith(b"%%EOF")
            report = PdfReader(BytesIO(response.content), strict=True)
            contents = "\n".join(page.extract_text() for page in report.pages)
            assert all(f"LKR {amount}" in contents for amount in result["totals"].values())
        else:
            transactions = list(csv.DictReader(StringIO(response.content.decode("utf-8-sig"))))
            assert {row["Transaction type"]: row["Amount"] for row in transactions} == {
                "INCOME": result["totals"]["income"], "EXPENSE": result["totals"]["expenses"],
            }
            assert next(row["Note"] for row in transactions if row["Transaction type"] == "EXPENSE") == note
    with engine.connect() as connection:
        assert wallet_discrepancies(connection) == 0
        assert reservation_discrepancies(connection) == 0
    path = "/api/v1/reports/transactions/csv"
    assert client.get(path, headers=owner, params={
        "start_date": "2023-02-01", "end_date": "2024-02-02",
    }).status_code == 422
    def broken_renderer(*_args):
        raise ValueError("Private fixture transaction description")

    with monkeypatch.context() as failure:
        failure.setattr(reports, "render_pdf", broken_renderer)
        response = client.get("/api/v1/reports/financial-summary/pdf", headers=owner, params=params)
        assert response.status_code == 503
        assert response.json() == {"detail": "Report generation is unavailable."}
        assert response.headers["cache-control"] == "no-store"
    monkeypatch.setitem(ROW_LIMITS, "csv", 1)
    assert client.get(path, headers=owner, params=params).status_code == 422
    assert client.post("/api/v1/auth/logout", headers=owner).status_code == 204
    assert client.get(path, headers=owner, params=params).status_code == 401


def test_pdf_paginates_long_text_and_repeats_headers():
    day = date(2024, 2, 29)
    rows = [SimpleNamespace(
        business_date=day, kind="EXPENSE", title=f"Café item {index}",
        category="Food", wallet="Cash", amount=Decimal("1.01"),
        note='සිංහල தமிழ் ' + 'A long note with literal <b>tags</b> and text. ' * 12,
    ) for index in range(25)]
    content = render_pdf(rows, day, day, datetime(2024, 2, 29, tzinfo=UTC))
    report = PdfReader(BytesIO(content), strict=True)
    assert len(report.pages) > 1
    page_text = [page.extract_text() for page in report.pages]
    assert "LKR 25.25" in page_text[0]
    assert "Café item 0" in page_text[0]
    assert "Café item 24" in page_text[-1]
    assert "Transaction and note" in page_text[-1]
    assert "[unsupported text]" in page_text[-1]
    assert "<b>tags</b>" in "\n".join(page_text)
    assert f"Page {len(page_text)}" in page_text[-1]


def test_alert_workflow_and_dashboard(context):
    client, _, engine, _ = context
    _, owner, income, expense, transfer, _ = setup(context, "alerts", "100.00", "10.00")
    user_id = client.get("/api/v1/users/me", headers=owner).json()["id"]
    _, other = make_owner(context, "alerts_other")
    today = datetime.now(COLOMBO).date()
    day = today.isoformat()
    yesterday = (today - timedelta(days=1)).isoformat()
    month = day[:7]
    wallet = expense["wallet_id"]
    category = expense["category_id"]
    notifications = "/api/v1/notifications"
    settings = "/api/v1/settings"

    def get(path, **params):
        response = client.get(f"/api/v1{path}", headers=owner, params=params)
        assert response.status_code == 200, path
        return response.json()

    def post(path, body, status=201, key=False):
        headers = {**owner, "Idempotency-Key": str(uuid4())} if key else owner
        response = client.post(f"/api/v1{path}", headers=headers, json=body)
        assert response.status_code == status, path
        return response.json()

    def sync():
        reply = client.post(f"{notifications}/sync", headers=owner)
        assert reply.status_code == 200
        return reply.json()["created_count"]

    prefs = get("/settings")
    assert client.patch(settings, headers=owner, json={
        "expected_version": prefs["version"], "theme_mode": "SYSTEM", "bill_reminder_days": 4,
    }).status_code == 200
    post("/budgets", {"scope": "OVERALL", "month": month, "amount": "10.00", "warning_threshold": 80})
    post("/budgets", {"scope": "CATEGORY", "month": month, "category_id": category, "amount": "10.00",
                      "warning_threshold": 80})
    assert income_post(client, owner, {**income, "amount": "4.01", "income_date": day}).status_code == 201
    assert expense_post(client, owner, {**expense, "amount": "8.00", "expense_date": day}).status_code == 201
    replies = race(*(lambda: client.post(f"{notifications}/sync", headers=owner) for _ in range(2)))
    assert [reply.status_code for reply in replies] == [200, 200]
    assert sorted(reply.json()["created_count"] for reply in replies) == [0, 2]
    assert expense_post(client, owner, {**expense, "amount": "2.00", "expense_date": day}).status_code == 201
    assert sync() == 2
    assert expense_post(client, owner, {**expense, "amount": "0.01", "expense_date": day}).status_code == 201
    assert sync() == 2 and sync() == 0

    goal = post("/savings-goals", {"name": "Fixture goal", "target": "20.00"})
    post(f"/savings-goals/{goal['id']}/contributions", {"wallet_id": wallet, "amount": "20.00"}, key=True)
    bill_paths = []
    for due in (yesterday, day, (today + timedelta(days=4)).isoformat()):
        bill = post("/bills", {"title": "Fixture bill", "amount": "2.00", "due_date": due,
                               "category_id": category, "preferred_wallet_id": wallet})
        bill_paths.append(f"/bills/{bill['id']}")
    schedule = post("/recurring-transactions", {
        "kind": "EXPENSE", "title": "Fixture schedule", "amount": "1.00",
        "start_date": day, "end_date": day, "frequency": "DAILY", "wallet_id": wallet,
        "category_id": category,
    })
    recurring = f"/recurring-transactions/{schedule['id']}"
    before = get("/dashboard/overview")
    assert sync() == 8 and sync() == 0
    after = get("/dashboard/overview")
    for key in ("current_total_balance", "reserved_balance", "monthly_expenses", "expense_count"):
        assert before[key] == after[key]
    assert get(f"{recurring}/occurrences")["items"] == []
    preview = get("/dashboard/planning")
    assert preview["budget"]["overall"]["status"] == "EXCEEDED"
    assert len(preview["budget_warnings"]) == 1
    assert preview["unread_notifications"] == 14
    assert [len(preview[key]) for key in (
        "savings", "upcoming_bills", "overdue_bills", "due_bills", "due_recurring",
    )] == [1, 1, 1, 1, 1]

    first = get("/notifications", limit=3, unread=True)
    assert len(first["items"]) == 3 and first["next_offset"] == 3
    alert = first["items"][0]["id"]
    assert client.patch(f"{notifications}/{alert}/read", headers=other).status_code == 404
    assert client.get(notifications, headers=other).json()["items"] == []
    assert client.patch(f"{notifications}/{alert}/read", headers=owner).status_code == 200
    assert get("/notifications/unread-count")["unread_count"] == 13
    assert len(get("/notifications", type="BUDGET_EXCEEDED")["items"]) == 2
    assert client.post(f"{notifications}/read-all", headers=owner).json()["updated_count"] == 13
    assert client.post(f"{notifications}/read-all", headers=owner).json()["updated_count"] == 0

    post(f"{recurring}/execute", {"occurrence_date": day}, key=True)
    post(f"{bill_paths[0]}/pay", {"wallet_id": wallet, "payment_date": day, "expected_version": 1}, key=True)
    assert transfer_post(client, owner, {**transfer, "transfer_date": day}).status_code == 201
    for period in ("day", "week", "month"):
        analytics = get("/analytics/overview", period=period, start_date=day)["totals"]
        assert analytics == {"income": "4.01", "expenses": "13.01", "net_cash_flow": "-9.00"}
    assert get("/dashboard/overview")["reserved_balance"] == "20.00"
    assert get("/dashboard/planning")["due_recurring"] == []
    assert client.patch(settings, headers=owner, json={"expected_version": 2, "bill_reminder": False}).status_code == 200
    post("/bills", {"title": "Disabled reminder", "amount": "1.00", "due_date": day, "category_id": category})
    assert sync() == 0
    deleted = client.request("DELETE", "/api/v1/users/me", headers=owner, json={"current_password": PASSWORD})
    assert deleted.status_code == 204
    assert client.get(notifications, headers=owner).status_code == 401
    with engine.connect() as connection:
        for table in ("user_settings", "financial_notifications", "refresh_sessions"):
            assert connection.scalar(text(f"SELECT count(*) FROM {table} WHERE user_id = :owner"),
                                     {"owner": user_id}) == 0
        assert wallet_discrepancies(connection) == reservation_discrepancies(connection) == 0
        assert planning_discrepancies(connection) == (0, 0)

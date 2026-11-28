from datetime import date
from uuid import uuid4

import pytest

from app.auth.errors import AuthError
from app.financial import service as financial

from app.financial.reconciliation import reservation_discrepancies, wallet_discrepancies
from app.recurring.calendar import next_date
from test_authentication import context
from test_expenses import race, remove, setup

BASE = "/api/v1/recurring-transactions"


def test_execution_rolls_back_posting_and_keeps_same_date_on_failure(context, monkeypatch):
    client, _, engine, _ = context
    _, owner, _, expense = setup(context, "occurrence-rollback", "20.00")
    data = {key: value for key, value in expense.items() if key not in {"expense_date", "currency"}}
    data.update(kind="EXPENSE", frequency="MONTHLY", start_date="2024-02-29")
    created = client.post(BASE, headers=owner, json=data)
    assert created.status_code == 201
    path = f"{BASE}/{created.json()['id']}"
    headers = {**owner, "Idempotency-Key": str(uuid4())}
    body = {"occurrence_date": "2024-02-29"}

    def fail(*_args):
        raise AuthError(409, "Synthetic execution rollback")

    with monkeypatch.context() as injected:
        injected.setattr(financial, "persist_replay", fail)
        failed = client.post(f"{path}/execute", headers=headers, json=body)
        assert failed.status_code == 409
    assert client.get(f"{path}/occurrences", headers=owner).json()["items"] == []
    assert client.get("/api/v1/expenses", headers=owner).json()["items"] == []
    assert client.get(path, headers=owner).json()["next_date"] == body["occurrence_date"]
    assert client.post(f"{path}/execute", headers=headers, json=body).status_code == 201
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0


@pytest.mark.parametrize(("anchor", "current", "frequency", "expected"), [
    (date(2024, 1, 31), date(2024, 1, 31), "MONTHLY", date(2024, 2, 29)),
    (date(2024, 1, 31), date(2024, 2, 29), "MONTHLY", date(2024, 3, 31)),
    (date(2024, 2, 29), date(2027, 2, 28), "YEARLY", date(2028, 2, 29)),
    (date(2024, 2, 29), date(2024, 2, 29), "DAILY", date(2024, 3, 1)),
    (date(2024, 2, 29), date(2024, 2, 29), "WEEKLY", date(2024, 3, 7)),
])
def test_calendar_anchor(anchor, current, frequency, expected):
    assert next_date(anchor, current, frequency) == expected


def test_occurrence_executes_once_and_deleted_financial_record_is_not_reposted(context):
    client, _, engine, _ = context
    _, owner, income, _ = setup(context, "recurring")
    _, foreign, _, _ = setup(context, "other")
    data = {key: value for key, value in income.items() if key not in {"income_date", "currency"}}
    data.update(kind="INCOME", frequency="MONTHLY", start_date="2024-01-31", end_date="2024-02-29")
    response = client.post(BASE, headers=owner, json=data)
    assert response.status_code == 201
    schedule = response.json()
    path = f"{BASE}/{schedule['id']}"
    assert client.get(path, headers=foreign).status_code == 404
    paused = client.post(f"{path}/pause", headers={**owner, "If-Match": "1"})
    assert paused.status_code == 200
    assert client.get(f"{BASE}/due", headers=owner).json()["items"] == []
    resumed = client.post(f"{path}/resume", headers={**owner, "If-Match": "2"})
    assert resumed.status_code == 200
    body = {"occurrence_date": "2024-01-31"}
    headers = [{**owner, "Idempotency-Key": str(uuid4())} for _ in range(2)]
    responses = race(*(lambda h=h: client.post(f"{path}/execute", headers=h, json=body) for h in headers))
    assert sorted(r.status_code for r in responses) == [201, 409]
    index = next(i for i, r in enumerate(responses) if r.status_code == 201)
    first = responses[index].json()
    assert client.post(f"{path}/execute", headers=headers[index], json=body).json() == first
    assert client.get(path, headers=owner).json()["next_date"] == "2024-02-29"
    assert remove(client, owner, f"/api/v1/incomes/{first['income_id']}", 1).status_code == 204
    assert client.post(f"{path}/execute", headers=headers[index], json=body).json() == first
    feb = client.post(f"{path}/execute", headers=headers[1-index], json={"occurrence_date": "2024-02-29"})
    assert feb.status_code == 201
    assert client.get(path, headers=owner).json()["status"] == "FINISHED"
    assert len(client.get(f"{path}/occurrences", headers=owner).json()["items"]) == 2
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0

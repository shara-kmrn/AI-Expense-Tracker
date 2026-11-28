from uuid import uuid4

from sqlalchemy import text

from app.auth.errors import AuthError
from app.financial import service as financial
from app.financial.reconciliation import planning_discrepancies, reservation_discrepancies, wallet_discrepancies
from test_authentication import context
from test_expenses import race, remove, setup

BILLS = "/api/v1/bills"
BUDGETS = "/api/v1/budgets"
SAVINGS = "/api/v1/savings-goals"
RECURRING = "/api/v1/recurring-transactions"


def test_cross_module_posting_and_account_cleanup(context):
    client, _, engine, _ = context
    account, owner, _, expense = setup(context, "bill", "30.00")
    _, other, _, _ = setup(context, "bill-foreign")
    wallet_id = expense["wallet_id"]
    category = expense["category_id"]
    month = "2024-02"
    payments = {"wallet_id": wallet_id, "expected_version": 1, "payment_date": "2024-02-29"}
    budget = client.post(BUDGETS, headers=owner, json={"scope": "OVERALL", "month": month, "amount": "10.00"})
    assert budget.status_code == 201
    goal = client.post(SAVINGS, headers=owner, json={"name": "Reserve", "target": "25.00"}).json()
    goal_path = f"{SAVINGS}/{goal['id']}"
    movement_key = str(uuid4())
    assert client.post(f"{goal_path}/contributions", headers={**owner, "Idempotency-Key": movement_key},
                       json={"wallet_id": wallet_id, "amount": "25.00"}).status_code == 201
    bill_response = client.post(BILLS, headers=owner, json={
        "title": "Utility", "amount": "7.01", "due_date": "2024-02-01",
        "category_id": category, "preferred_wallet_id": wallet_id,
    })
    assert bill_response.status_code == 201
    bill = bill_response.json()
    bill_path = f"{BILLS}/{bill['id']}"
    assert bill["due_status"] == "OVERDUE"
    assert client.get(bill_path, headers=other).status_code == 404
    assert client.get(f"{bill_path}/payments", headers=other).status_code == 404
    assert client.get(f"{BILLS}/summary", headers=owner).json()["outstanding"] == "7.01"
    assert client.get(f"/api/v1/wallets/{wallet_id}", headers=owner).json()["current_balance"] == "30.00"

    key = str(uuid4())
    first = client.post(f"{bill_path}/pay", headers={**owner, "Idempotency-Key": key}, json=payments)
    assert first.status_code == 409
    assert client.get(f"{bill_path}/payments", headers=owner).json()["items"] == []
    assert client.post(f"{goal_path}/withdrawals", headers={**owner, "Idempotency-Key": movement_key},
                       json={"wallet_id": wallet_id, "amount": "10.00"}).status_code == 201
    schedule = client.post(RECURRING, headers=owner, json={
        "kind": "EXPENSE", "title": "Subscription", "amount": "4.99", "start_date": "2024-02-29",
        "end_date": "2024-02-29", "frequency": "MONTHLY", "wallet_id": wallet_id, "category_id": category,
    })
    assert schedule.status_code == 201
    executed = client.post(f"{RECURRING}/{schedule.json()['id']}/execute",
                           headers={**owner, "Idempotency-Key": key}, json={"occurrence_date": "2024-02-29"})
    assert executed.status_code == 201

    keys = [key, str(uuid4())]
    results = race(*(lambda k=k: client.post(f"{bill_path}/pay",
                   headers={**owner, "Idempotency-Key": k}, json=payments) for k in keys))
    assert sorted(r.status_code for r in results) == [201, 409]
    index = next(i for i, r in enumerate(results) if r.status_code == 201)
    payment = results[index].json()
    replay_headers = {**owner, "Idempotency-Key": keys[index]}
    assert client.post(f"{bill_path}/pay", headers=replay_headers, json=payments).json() == payment
    assert client.post(f"{bill_path}/pay", headers=replay_headers,
                       json={**payments, "note": "Different"}).status_code == 409
    assert client.get(bill_path, headers=owner).json()["status"] == "PAID"
    assert client.get(f"{BILLS}/summary", headers=owner).json()["outstanding"] == "0.00"
    expense_path = f"/api/v1/expenses/{payment['expense_id']}"
    assert client.get(expense_path, headers=owner).json()["bill_payment_protected"] is True
    assert client.get(expense_path, headers=other).status_code == 404
    changed = client.patch(expense_path, headers=owner, json={"amount": "1.00", "expected_version": 1})
    assert changed.status_code == 409
    assert remove(client, owner, expense_path, 1).status_code == 409

    overview = client.get("/api/v1/dashboard/overview", headers=owner, params={"month": month}).json()
    assert (overview["monthly_expenses"], overview["current_total_balance"]) == ("12.00", "18.00")
    activity = client.get("/api/v1/dashboard/transactions", headers=owner).json()["items"]
    assert {row["id"] for row in activity} == {payment["expense_id"], executed.json()["expense_id"]}
    budget_details = client.get(f"{BUDGETS}/{budget.json()['id']}", headers=owner).json()
    assert (budget_details["spent"], budget_details["overspent"]) == ("12.00", "2.00")
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0
        assert planning_discrepancies(conn) == (0, 0)
    profile = client.get("/api/v1/users/me", headers=owner).json()
    deleted = client.request("DELETE", "/api/v1/users/me", headers=owner, json={"current_password": account["password"]})
    assert deleted.status_code == 204
    with engine.connect() as conn:
        for table in ("budgets", "savings_goals", "savings_movements", "recurring_schedules", "recurring_occurrences", "bills", "bill_payments"):
            assert conn.scalar(text(f"SELECT count(*) FROM {table} WHERE user_id=:owner"), {"owner": profile["id"]}) == 0


def test_bill_payment_rolls_back_after_expense_and_payment_are_flushed(context, monkeypatch):
    client, _, engine, _ = context
    _, owner, _, expense = setup(context, "bill-rollback", "16.00")
    wallet_id = expense["wallet_id"]
    created = client.post(BILLS, headers=owner, json={
        "title": "Utility", "amount": "7.01", "due_date": "2024-02-29", "category_id": expense["category_id"],
    })
    assert created.status_code == 201
    path = f"{BILLS}/{created.json()['id']}"
    headers = {**owner, "Idempotency-Key": str(uuid4())}
    data = {"wallet_id": wallet_id, "expected_version": 1, "payment_date": "2024-02-29"}

    def fail(*_args):
        raise AuthError(409, "Synthetic failure before replay commit")

    with monkeypatch.context() as injected:
        injected.setattr(financial, "persist_replay", fail)
        reply = client.post(f"{path}/pay", headers=headers, json=data)
        assert reply.status_code == 409
    assert client.get(path, headers=owner).json()["status"] == "UNPAID"
    assert client.get(f"{path}/payments", headers=owner).json()["items"] == []
    assert client.get(f"/api/v1/wallets/{wallet_id}", headers=owner).json()["current_balance"] == "16.00"
    assert client.get("/api/v1/expenses", headers=owner).json()["items"] == []
    assert client.post(f"{path}/pay", headers=headers, json=data).status_code == 201
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0
        assert planning_discrepancies(conn) == (0, 0)

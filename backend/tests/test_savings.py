from uuid import uuid4

from app.financial.reconciliation import reservation_discrepancies, wallet_discrepancies
from test_authentication import context
from test_expenses import post, race, remove, setup
from test_incomes import post as add_income
from test_transfers import post as transfer, reverse
from test_wallets import create as create_wallet

BASE = "/api/v1/savings-goals"


def test_reservation_lifecycle_protects_balances(context):
    client, _, engine, _ = context
    _, owner, _, expense = setup(context, "reserved", "20.00")
    _, other, _, _ = setup(context, "other", "20.00")
    wallet_id = expense["wallet_id"]
    bank = create_wallet(client, owner, name="Reserve bank", opening_balance="9.00").json()["id"]
    response = client.post(BASE, headers=owner, json={"name": "Emergency fund", "target": "18.01"})
    assert response.status_code == 201
    goal = response.json()
    path = f"{BASE}/{goal['id']}"
    assert client.get(path, headers=other).status_code == 404
    key = str(uuid4())
    headers = {**owner, "Idempotency-Key": key}
    contribution = {"wallet_id": wallet_id, "amount": "15.01"}
    first = client.post(f"{path}/contributions", headers=headers, json=contribution)
    assert first.status_code == 201
    assert client.post(f"{path}/contributions", headers=headers, json=contribution).json() == first.json()
    assert client.post(f"{path}/contributions", headers=headers, json={**contribution, "amount": "15.02"}).status_code == 409
    current = client.get(f"/api/v1/wallets/{wallet_id}", headers=owner).json()
    assert (current["current_balance"], current["reserved_balance"], current["available_balance"]) == ("20.00", "15.01", "4.99")
    assert post(client, owner, {**expense, "amount": "5.00"}).status_code == 409
    second = client.post(f"{path}/contributions", headers={**owner, "Idempotency-Key": str(uuid4())},
                         json={"wallet_id": bank, "amount": "3.00"})
    assert second.status_code == 201
    assert client.get(path, headers=owner).json()["status"] == "COMPLETED"
    assert client.post(f"{path}/archive", headers={**owner, "If-Match": "1"}).status_code == 409
    release = client.post(f"{path}/withdrawals", headers=headers, json={"wallet_id": wallet_id, "amount": "1.01"})
    assert release.status_code == 201
    assert client.get(path, headers=owner).json()["status"] == "ACTIVE"
    assert post(client, owner, {**expense, "amount": "5.00"}).status_code == 201
    assert len(client.get(f"{path}/history", headers=owner).json()["items"]) == 3
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0


def test_contribution_and_expense_share_wallet_lock(context):
    client, _, engine, _ = context
    _, owner, _, expense = setup(context, "reservation-race", "10.00")
    goal = client.post(BASE, headers=owner, json={"name": "Reserve", "target": "10.00"}).json()
    path = f"{BASE}/{goal['id']}/contributions"
    body = {"wallet_id": expense["wallet_id"], "amount": "7.00"}
    replies = race(
        lambda: client.post(path, headers={**owner, "Idempotency-Key": str(uuid4())}, json=body),
        lambda: post(client, owner, {**expense, "amount": "7.00"}),
    )
    assert sorted(reply.status_code for reply in replies) == [201, 409]
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0


def test_income_reduction_and_transfer_reversal_cannot_spend_reservations(context):
    client, _, engine, _ = context
    _, owner, income, _ = setup(context, "protected-debits", "0")
    wallet_id = income["wallet_id"]
    other = create_wallet(client, owner, name="Second wallet").json()["id"]
    added = add_income(client, owner, {**income, "amount": "20.00"}).json()
    goal = client.post(BASE, headers=owner, json={"name": "Reserve", "target": "20.00"}).json()
    path = f"{BASE}/{goal['id']}/contributions"
    assert client.post(path, headers={**owner, "Idempotency-Key": str(uuid4())},
                       json={"wallet_id": wallet_id, "amount": "12.00"}).status_code == 201
    income_path = f"/api/v1/incomes/{added['id']}"
    assert client.patch(income_path, headers=owner, json={"amount": "11.00", "expected_version": 1}).status_code == 409
    assert remove(client, owner, income_path, 1).status_code == 409
    draft = {"source_wallet_id": wallet_id, "destination_wallet_id": other, "currency": "LKR",
             "transfer_date": "2024-02-29", "amount": "9.00"}
    assert transfer(client, owner, draft).status_code == 409
    moved = transfer(client, owner, {**draft, "amount": "8.00"})
    assert moved.status_code == 201
    assert client.post(path, headers={**owner, "Idempotency-Key": str(uuid4())},
                       json={"wallet_id": other, "amount": "1.00"}).status_code == 201
    assert reverse(client, owner, moved.json()["id"]).status_code == 409
    with engine.connect() as conn:
        assert wallet_discrepancies(conn) == reservation_discrepancies(conn) == 0

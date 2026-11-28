from argparse import Namespace
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from alembic.util import CommandError
from sqlalchemy import text

from test_authentication import assert_unauthorized, context
from test_expenses import post, race, remove, setup

BASE = "/api/v1/budgets"


def test_budget_lifecycle_uses_actual_owned_expenses(context):
    client, _, _, _ = context
    _, owner, income, expense = setup(context, "budget", "100")
    _, other, _, foreign = setup(context, "foreign", "100")
    data = {"scope": "OVERALL", "month": "2024-02", "amount": "10.00"}
    assert_unauthorized(client.get(BASE))
    overall = client.post(BASE, headers=owner, json=data)
    assert overall.status_code == 201
    budget = overall.json()
    path = f"{BASE}/{budget['id']}"
    assert (budget["spent"], budget["remaining"], budget["status"]) == ("0.00", "10.00", "WITHIN_LIMIT")
    assert client.post(BASE, headers=owner, json=data).status_code == 409
    assert client.get(path, headers=other).status_code == 404
    for category, status in ((income["category_id"], 409), (foreign["category_id"], 404),
                             (expense["category_id"], 201)):
        reply = client.post(BASE, headers=owner, json={
            **data, "scope": "CATEGORY", "category_id": category,
        })
        assert reply.status_code == status
    recorded = post(client, owner, {**expense, "amount": "8.00"})
    assert recorded.status_code == 201
    tx = f"/api/v1/expenses/{recorded.json()['id']}"
    row = client.get(path, headers=owner).json()
    assert (row["spent"], row["status"], row["utilization_percent"]) == ("8.00", "APPROACHING_LIMIT", "80.00")
    assert post(client, owner, {**expense, "amount": "11.00", "expense_date": "2024-03-01"}).status_code == 201
    change = client.patch(tx, headers=owner, json={"amount": "10.00", "expected_version": 1})
    assert change.status_code == 200
    assert client.get(path, headers=owner).json()["status"] == "LIMIT_REACHED"
    change = client.patch(tx, headers=owner, json={"amount": "12.01", "expected_version": 2})
    assert change.status_code == 200
    summary = client.get(f"{BASE}/summary", headers=owner, params={"month": "2024-02"}).json()
    assert summary["category_budget_count"] == 1
    assert (summary["overall"]["spent"], summary["overall"]["overspent"]) == ("12.01", "2.01")
    assert client.patch(path, headers=owner, json={"amount": "20.01", "expected_version": 2}).status_code == 409
    assert client.patch(path, headers=owner, json={"amount": "20.01", "expected_version": 1}).status_code == 200
    assert remove(client, owner, tx, 3).status_code == 204
    assert client.get(path, headers=owner).json()["spent"] == "0.00"
    assert remove(client, owner, path, 2).status_code == 204
    archived = client.get(BASE, headers=owner, params={"archived": True}).json()["items"]
    assert [item["id"] for item in archived] == [budget["id"]]
    assert client.post(BASE, headers=owner, json=data).status_code == 201


def test_concurrent_budget_uniqueness_and_populated_downgrade_guard(context):
    client, _, engine, _ = context
    _, owner, _, _ = setup(context, "unique-budget")
    data = {"scope": "OVERALL", "month": "2024-02", "amount": "1.01"}
    replies = race(*(lambda: client.post(BASE, headers=owner, json=data) for _ in range(2)))
    assert sorted(reply.status_code for reply in replies) == [201, 409]
    config = Config(str(Path(__file__).resolve().parents[1] / "alembic.ini"))
    config.cmd_opts = Namespace(x=["target=test"])
    with engine.connect() as conn, conn.begin():
        config.attributes["connection"] = conn
        with pytest.raises(CommandError, match="Budget history exists"):
            command.downgrade(config, "0008")
        conn.rollback()
    with engine.connect() as conn:
        assert conn.scalar(text("SELECT version_num FROM alembic_version")) == "0012"

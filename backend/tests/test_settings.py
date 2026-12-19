from concurrent.futures import ThreadPoolExecutor

import pytest
from sqlalchemy import text

from test_authentication import account, bearer, context, login, register

PATH = "/api/v1/settings"


def make_owner(context, label):
    client = context[0]
    payload = account(context, label)
    registered = register(client, payload)
    assert registered.status_code == 201
    return registered.json()["id"], bearer(login(client, payload).json()["access_token"])


def test_settings_provisioning_and_isolation(context):
    client, _, engine, _ = context
    user_id, owner = make_owner(context, "settings")
    _, other = make_owner(context, "settings_other")
    assert client.get(PATH).status_code == 401
    with engine.connect() as connection:
        query = text("SELECT count(*) FROM user_settings WHERE user_id = :owner")
        assert connection.scalar(query, {"owner": user_id}) == 0
    defaults = client.get(PATH, headers=owner)
    assert defaults.status_code == 200
    assert defaults.headers["cache-control"] == "no-store"
    body = defaults.json()
    assert (body["theme_mode"], body["currency"], body["bill_reminder_days"], body["version"]) == (
        "DARK", "LKR", 3, 1,
    )
    assert all(body[key] for key in (
        "notifications_enabled", "budget_warning", "budget_overspending", "bill_reminder",
        "bill_overdue", "savings_milestone", "recurring_reminder",
    ))
    assert client.get(PATH, headers=owner).json() == body
    saved = client.patch(PATH, headers=owner, json={
        "expected_version": 1, "theme_mode": "LIGHT", "notifications_enabled": False,
        "bill_reminder_days": 7,
    })
    assert saved.status_code == 200
    assert saved.json()["version"] == 2
    assert not saved.json()["notifications_enabled"]
    assert client.get(PATH, headers=owner).json() == saved.json()
    assert client.get(PATH, headers=other).json()["theme_mode"] == "DARK"
    assert client.patch(PATH, headers=owner, json={
        "expected_version": 1, "theme_mode": "SYSTEM",
    }).status_code == 409


@pytest.mark.parametrize("invalid", [
    {"currency": "USD"}, {"theme_mode": "auto"}, {"bill_reminder_days": -1},
    {"bill_reminder_days": 31}, {"bill_reminder_days": "3"},
    {"notifications_enabled": "false"}, {"user_id": "unexpected"}, {},
])
def test_settings_reject_invalid_updates(context, invalid):
    client = context[0]
    _, owner = make_owner(context, "invalid")
    response = client.patch(PATH, headers=owner, json={"expected_version": 1, **invalid})
    assert response.status_code == 422
    assert response.headers["cache-control"] == "no-store"
    assert response.json() == {"detail": "Invalid request"}


def test_settings_concurrent_updates(context):
    client = context[0]
    _, owner = make_owner(context, "settings_race")

    def save(theme):
        return client.patch(PATH, headers=owner, json={"expected_version": 1, "theme_mode": theme})

    with ThreadPoolExecutor(max_workers=2) as executor:
        responses = list(executor.map(save, ["LIGHT", "SYSTEM"]))
    assert sorted(response.status_code for response in responses) == [200, 409]
    winner = next(response.json() for response in responses if response.status_code == 200)
    assert client.get(PATH, headers=owner).json() == winner

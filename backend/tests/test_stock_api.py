from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from sqlalchemy import func, select

from app.models import Medication, StockTransaction


def create_medication(client, *, name="Stock Test Medicine", status="active") -> dict:
    response = client.post(
        "/api/v1/medications",
        json={"medicine_name": name, "status": status},
    )
    assert response.status_code == 201, response.text
    return response.json()


def set_stock_settings(
    client,
    medication_id: int,
    *,
    unit="tablet",
    threshold="5",
) -> dict:
    response = client.put(
        f"/api/v1/medications/{medication_id}/stock/settings",
        json={"quantity_unit": unit, "low_stock_threshold": threshold},
    )
    assert response.status_code == 200, response.text
    return response.json()


def add_stock(
    client,
    medication_id: int,
    transaction_type: str,
    quantity: str,
    *,
    unit="tablet",
    reason=None,
):
    return client.post(
        f"/api/v1/medications/{medication_id}/stock/transactions",
        json={
            "transaction_type": transaction_type,
            "quantity": quantity,
            "quantity_unit": unit,
            "reason": reason,
        },
    )


def add_dose_event(client, medication_id: int, *, quantity="1.25") -> int:
    schedule_response = client.post(
        f"/api/v1/medications/{medication_id}/schedules",
        json={
            "scheduled_time": "08:00:00",
            "dose_quantity": quantity,
            "dose_unit": "tablet",
            "recurrence_days": ["monday"],
            "start_date": "2026-01-05",
        },
    )
    assert schedule_response.status_code == 201, schedule_response.text
    generation_response = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-05"},
    )
    assert generation_response.status_code == 200
    assert generation_response.json()["created_count"] == 1
    events = client.get(
        f"/api/v1/dose-events?date=2026-01-05&medication_id={medication_id}"
    ).json()
    assert len(events) == 1
    return events[0]["id"]


def get_stock(client, medication_id: int) -> dict:
    response = client.get(f"/api/v1/medications/{medication_id}/stock")
    assert response.status_code == 200, response.text
    return response.json()


def change_dose_status(client, event_id: int, status: str):
    return client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={"status": status},
    )


def test_stock_transactions_calculate_decimal_balance_and_persist(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    initial = add_stock(client, medication["id"], "initial_stock", "30")
    addition = add_stock(client, medication["id"], "addition", "10")
    adjustment = add_stock(
        client,
        medication["id"],
        "adjustment",
        "-1.125",
        reason="Inventory correction",
    )

    assert initial.status_code == 201
    assert initial.json()["transaction_type"] == "initial_stock"
    assert addition.status_code == 201
    assert adjustment.status_code == 201
    stock = get_stock(client, medication["id"])
    assert stock["current_quantity"] == "38.875"
    assert stock["quantity_unit"] == "tablet"
    assert stock["stock_status"] == "sufficient"

    history = client.get(f"/api/v1/medications/{medication['id']}/stock/transactions")
    assert [item["transaction_type"] for item in history.json()] == [
        "initial_stock",
        "addition",
        "adjustment",
    ]
    assert history.json()[2]["reason"] == "Inventory correction"

    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(StockTransaction)) == 3
    with session_factory() as session:
        persisted = session.get(Medication, medication["id"])
        assert persisted is not None
        assert persisted.stock_on_hand == Decimal("38.875")


def test_stock_transaction_validation_and_missing_medication(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)

    assert add_stock(client, 999, "addition", "1").status_code == 404
    for transaction_type, quantity in (
        ("initial_stock", "0"),
        ("addition", "-1"),
        ("adjustment", "0"),
    ):
        response = add_stock(client, medication["id"], transaction_type, quantity)
        assert response.status_code == 422

    assert (
        add_stock(client, medication["id"], "addition", "1", unit=" ").status_code
        == 422
    )
    assert client.get("/api/v1/medications/999/stock").status_code == 404
    assert client.get("/api/v1/medications/999/stock/transactions").status_code == 404


def test_stock_conflicts_prevent_invalid_ledger_changes(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    assert add_stock(client, medication["id"], "initial_stock", "2").status_code == 201

    duplicate_initial = add_stock(client, medication["id"], "initial_stock", "1")
    overspend = add_stock(client, medication["id"], "adjustment", "-2.001")
    wrong_unit = add_stock(client, medication["id"], "addition", "1", unit="capsule")
    assert duplicate_initial.status_code == 409
    assert overspend.status_code == 409
    assert wrong_unit.status_code == 409
    assert get_stock(client, medication["id"])["current_quantity"] == "2.000"


def test_dose_status_and_stock_transactions_are_atomic_and_reversible(
    api_context,
) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    add_stock(client, medication["id"], "initial_stock", "10")
    event_id = add_dose_event(client, medication["id"])

    assert change_dose_status(client, event_id, "skipped").status_code == 200
    assert change_dose_status(client, event_id, "missed").status_code == 200
    assert get_stock(client, medication["id"])["current_quantity"] == "10.000"

    taken = change_dose_status(client, event_id, "taken")
    assert taken.status_code == 200, taken.text
    assert get_stock(client, medication["id"])["current_quantity"] == "8.750"
    repeated = change_dose_status(client, event_id, "taken")
    assert repeated.status_code == 200
    assert get_stock(client, medication["id"])["current_quantity"] == "8.750"

    skipped = change_dose_status(client, event_id, "skipped")
    assert skipped.status_code == 200
    assert skipped.json()["actual_taken_at"] is None
    assert get_stock(client, medication["id"])["current_quantity"] == "10.000"

    retaken = change_dose_status(client, event_id, "taken")
    assert retaken.status_code == 200
    assert get_stock(client, medication["id"])["current_quantity"] == "8.750"

    history = client.get(
        f"/api/v1/medications/{medication['id']}/stock/transactions"
    ).json()
    assert [row["transaction_type"] for row in history] == [
        "initial_stock",
        "dose_deduction",
        "dose_reversal",
        "dose_deduction",
    ]
    assert history[1]["dose_event_id"] == event_id
    assert history[2]["reversal_of_id"] == history[1]["id"]
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(StockTransaction)) == 4


def test_insufficient_stock_does_not_mark_dose_taken(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    add_stock(client, medication["id"], "initial_stock", "1")
    event_id = add_dose_event(client, medication["id"], quantity="2")

    response = change_dose_status(client, event_id, "taken")
    assert response.status_code == 409
    assert response.json()["error"]["message"] == (
        "Insufficient stock to record this dose as taken"
    )
    assert client.get(f"/api/v1/dose-events/{event_id}").json()["status"] == (
        "scheduled"
    )
    history = client.get(
        f"/api/v1/medications/{medication['id']}/stock/transactions"
    ).json()
    assert len(history) == 1
    assert get_stock(client, medication["id"])["current_quantity"] == "1.000"


def test_concurrent_taken_requests_create_one_deduction(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    add_stock(client, medication["id"], "initial_stock", "10")
    event_id = add_dose_event(client, medication["id"])

    def mark_taken(_: int) -> int:
        return change_dose_status(client, event_id, "taken").status_code

    with ThreadPoolExecutor(max_workers=2) as pool:
        statuses = list(pool.map(mark_taken, range(2)))

    assert statuses == [200, 200]
    with session_factory() as session:
        assert (
            session.scalar(
                select(func.count())
                .select_from(StockTransaction)
                .where(StockTransaction.transaction_type == "dose_deduction")
            )
            == 1
        )
    assert get_stock(client, medication["id"])["current_quantity"] == "8.750"


def test_low_stock_and_schedule_based_refill_estimates(api_context) -> None:
    client, _ = api_context
    profile = client.put(
        "/api/v1/profile",
        json={"timezone": "America/Los_Angeles"},
    )
    assert profile.status_code == 201

    low = create_medication(client, name="Low Stock Medicine")
    set_stock_settings(client, low["id"], threshold="5")
    add_stock(client, low["id"], "initial_stock", "3")
    schedule_response = client.post(
        f"/api/v1/medications/{low['id']}/schedules",
        json={
            "scheduled_time": "08:00:00",
            "dose_quantity": "1.25",
            "dose_unit": "tablet",
            "recurrence_days": [
                "monday",
                "tuesday",
                "wednesday",
                "thursday",
                "friday",
                "saturday",
                "sunday",
            ],
            "start_date": "2026-01-05",
        },
    )
    assert schedule_response.status_code == 201
    stock = get_stock(client, low["id"])
    assert stock["stock_status"] == "low"
    assert stock["estimated_days_remaining"] == "2.400"
    assert (
        stock["estimated_run_out_date"]
        == (
            datetime.now(ZoneInfo("America/Los_Angeles")).date() + timedelta(days=3)
        ).isoformat()
    )

    out = create_medication(client, name="Out of Stock Medicine")
    set_stock_settings(client, out["id"], threshold="2")
    add_stock(client, out["id"], "initial_stock", "1")
    assert add_stock(client, out["id"], "adjustment", "-1").status_code == 201
    assert get_stock(client, out["id"])["stock_status"] == "out_of_stock"

    unknown = create_medication(client, name="Unknown Stock Medicine")
    set_stock_settings(client, unknown["id"], threshold="10")
    unknown_stock = get_stock(client, unknown["id"])
    assert unknown_stock["current_quantity"] is None
    assert unknown_stock["stock_status"] == "unknown"

    completed = create_medication(
        client, name="Completed Stock Medicine", status="completed"
    )
    set_stock_settings(client, completed["id"], threshold="5")
    add_stock(client, completed["id"], "initial_stock", "1")
    discontinued = create_medication(
        client, name="Discontinued Stock Medicine", status="discontinued"
    )
    set_stock_settings(client, discontinued["id"], threshold="5")
    add_stock(client, discontinued["id"], "initial_stock", "1")

    low_stock = client.get("/api/v1/stock/low")
    assert low_stock.status_code == 200
    names = {item["medicine_name"] for item in low_stock.json()}
    assert "Low Stock Medicine" in names
    assert "Out of Stock Medicine" in names
    assert "Unknown Stock Medicine" not in names
    assert "Completed Stock Medicine" not in names
    assert "Discontinued Stock Medicine" not in names


def test_missing_schedule_or_quantity_returns_no_refill_estimate(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    add_stock(client, medication["id"], "initial_stock", "10")

    stock = get_stock(client, medication["id"])
    assert stock["estimated_days_remaining"] is None
    assert stock["estimated_run_out_date"] is None

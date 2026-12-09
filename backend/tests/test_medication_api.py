from datetime import date, datetime, time, timezone
from decimal import Decimal

from sqlalchemy import select

from app.models import DoseEvent, Medication, Schedule, StockTransaction


def test_create_medication_with_required_and_optional_fields(api_context) -> None:
    client, session_factory = api_context

    minimal = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Example Medicine"},
    )
    assert minimal.status_code == 201
    minimal_data = minimal.json()
    assert minimal_data["medicine_name"] == "Example Medicine"
    assert minimal_data["generic_name"] is None
    assert minimal_data["dosage"] is None
    assert minimal_data["start_date"] is None
    assert minimal_data["status"] == "active"

    full_payload = {
        "medicine_name": "Example Inhaler",
        "generic_name": "Example compound",
        "active_ingredients": [{"name": "Example ingredient", "amount": "5 mg"}],
        "strength": "5 mg",
        "dosage": "2.5",
        "dosage_unit": "ml",
        "route": "inhalation",
        "frequency": "twice daily",
        "instructions": "Use as directed",
        "start_date": "2026-01-01",
        "end_date": "2026-12-01",
        "status": "paused",
    }
    full = client.post("/api/v1/medications", json=full_payload)
    assert full.status_code == 201
    full_data = full.json()
    assert full_data["active_ingredients"] == full_payload["active_ingredients"]
    assert Decimal(full_data["dosage"]) == Decimal("2.5")
    assert full_data["route"] == "inhalation"
    assert full_data["status"] == "paused"
    assert full_data["discontinued_at"] is None

    with session_factory() as session:
        assert session.scalar(select(Medication).where(Medication.id == full_data["id"]))


def test_retrieve_and_list_medications(api_context) -> None:
    client, _ = api_context
    created = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Retrieve Test"},
    )
    medication_id = created.json()["id"]

    retrieved = client.get(f"/api/v1/medications/{medication_id}")
    listed = client.get("/api/v1/medications")

    assert retrieved.status_code == 200
    assert retrieved.json()["id"] == medication_id
    assert any(item["id"] == medication_id for item in listed.json())


def test_update_medication_details(api_context) -> None:
    client, _ = api_context
    created = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Before Update"},
    )
    medication_id = created.json()["id"]
    update = {
        "medicine_name": "After Update",
        "generic_name": "Updated generic",
        "active_ingredients": [{"name": "Test ingredient"}],
        "strength": "20 mg",
        "dosage": "1.25",
        "dosage_unit": "tablet",
        "route": "oral",
        "frequency": "once daily",
        "instructions": "With food",
        "start_date": "2026-02-01",
        "end_date": None,
    }

    response = client.put(f"/api/v1/medications/{medication_id}", json=update)

    assert response.status_code == 200
    assert response.json()["medicine_name"] == "After Update"
    assert Decimal(response.json()["dosage"]) == Decimal("1.25")
    assert response.json()["status"] == "active"


def test_filter_by_status_and_search_by_names(api_context) -> None:
    client, _ = api_context
    client.post(
        "/api/v1/medications",
        json={
            "medicine_name": "Morning Tablet",
            "generic_name": "Example compound",
            "status": "active",
        },
    )
    client.post(
        "/api/v1/medications",
        json={"medicine_name": "Evening Capsule", "status": "paused"},
    )

    active = client.get("/api/v1/medications", params={"status": "active"})
    by_medicine_name = client.get(
        "/api/v1/medications", params={"search": "MORNING"}
    )
    by_generic_name = client.get(
        "/api/v1/medications", params={"search": "compound"}
    )
    invalid_status = client.get(
        "/api/v1/medications", params={"status": "unknown"}
    )

    assert active.status_code == 200
    assert [item["medicine_name"] for item in active.json()] == ["Morning Tablet"]
    assert len(by_medicine_name.json()) == 1
    assert len(by_generic_name.json()) == 1
    assert invalid_status.status_code == 422


def test_status_changes_set_and_clear_discontinued_timestamp(api_context) -> None:
    client, _ = api_context
    created = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Status Test", "end_date": "2020-01-01"},
    )
    medication_id = created.json()["id"]
    assert created.json()["status"] == "active"

    discontinued = client.patch(
        f"/api/v1/medications/{medication_id}/status",
        json={"status": "discontinued"},
    )
    first_timestamp = discontinued.json()["discontinued_at"]
    assert discontinued.status_code == 200
    assert first_timestamp is not None
    assert discontinued.json()["status"] == "discontinued"

    repeated = client.patch(
        f"/api/v1/medications/{medication_id}/status",
        json={"status": "discontinued"},
    )
    assert repeated.json()["discontinued_at"] == first_timestamp

    resumed = client.patch(
        f"/api/v1/medications/{medication_id}/status",
        json={"status": "paused"},
    )
    assert resumed.json()["status"] == "paused"
    assert resumed.json()["discontinued_at"] is None


def test_invalid_dates_dosage_status_and_route_return_422(api_context) -> None:
    client, _ = api_context
    base = {"medicine_name": "Invalid Test"}

    invalid_date = client.post(
        "/api/v1/medications",
        json={**base, "start_date": "not-a-date"},
    )
    reversed_dates = client.post(
        "/api/v1/medications",
        json={
            **base,
            "start_date": "2026-02-01",
            "end_date": "2026-01-01",
        },
    )
    zero_dosage = client.post(
        "/api/v1/medications", json={**base, "dosage": "0"}
    )
    negative_dosage = client.post(
        "/api/v1/medications", json={**base, "dosage": "-1"}
    )
    too_precise = client.post(
        "/api/v1/medications", json={**base, "dosage": "1.1234"}
    )
    invalid_status = client.post(
        "/api/v1/medications", json={**base, "status": "unknown"}
    )
    invalid_route = client.post(
        "/api/v1/medications", json={**base, "route": "intravenous"}
    )

    assert invalid_date.status_code == 422
    assert reversed_dates.status_code == 422
    assert zero_dosage.status_code == 422
    assert negative_dosage.status_code == 422
    assert too_precise.status_code == 422
    assert invalid_status.status_code == 422
    assert invalid_route.status_code == 422
    assert client.patch(
        "/api/v1/medications/1/status", json={"status": "unknown"}
    ).status_code == 422


def test_missing_medication_returns_404_and_status_change_preserves_record(
    api_context,
) -> None:
    client, session_factory = api_context
    assert client.get("/api/v1/medications/999").status_code == 404
    assert client.put(
        "/api/v1/medications/999",
        json={"medicine_name": "Missing"},
    ).status_code == 404
    assert client.patch(
        "/api/v1/medications/999/status",
        json={"status": "paused"},
    ).status_code == 404

    created = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Preserved Record"},
    )
    medication_id = created.json()["id"]
    response = client.patch(
        f"/api/v1/medications/{medication_id}/status",
        json={"status": "discontinued"},
    )
    assert response.status_code == 200
    assert client.get(f"/api/v1/medications/{medication_id}").status_code == 200
    with session_factory() as session:
        medication = session.get(Medication, medication_id)
        assert medication is not None
        assert medication.status == "discontinued"


def test_medication_swagger_paths_are_available(api_context) -> None:
    client, _ = api_context
    assert client.get("/docs").status_code == 200
    paths = client.get("/openapi.json").json()["paths"]
    assert "/api/v1/medications" in paths
    assert "/api/v1/medications/{medication_id}" in paths
    assert "/api/v1/medications/{medication_id}/status" in paths


def test_status_change_preserves_related_history(api_context) -> None:
    client, session_factory = api_context
    with session_factory() as session:
        medication = Medication(medicine_name="History Test")
        session.add(medication)
        session.commit()
        medication_id = medication.id
        schedule = Schedule(
            medication_id=medication_id,
            scheduled_time=time(8),
            dose_quantity=Decimal("1"),
            dose_unit="tablet",
            start_date=date(2026, 1, 1),
        )
        session.add(schedule)
        session.flush()
        event = DoseEvent(
            schedule_id=schedule.id,
            medication_id=medication_id,
            scheduled_at=datetime(2026, 1, 2, 8, tzinfo=timezone.utc),
        )
        transaction = StockTransaction(
            medication_id=medication_id,
            transaction_type="initial",
            quantity=Decimal("10"),
        )
        session.add_all([event, transaction])
        session.commit()
        event_id = event.id
        transaction_id = transaction.id

    response = client.patch(
        f"/api/v1/medications/{medication_id}/status",
        json={"status": "discontinued"},
    )
    assert response.status_code == 200

    with session_factory() as session:
        reloaded = session.get(Medication, medication_id)
        assert reloaded is not None
        assert session.get(DoseEvent, event_id) is not None
        assert session.get(StockTransaction, transaction_id) is not None

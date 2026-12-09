from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import pytest
from sqlalchemy import func, select

from app.models import DoseEvent
from app.schemas.dose_event import DoseGenerationRequest
from app.services.dose_events import generate_dose_events


def create_medication(client, *, status="active") -> dict:
    response = client.post(
        "/api/v1/medications",
        json={"medicine_name": "Schedule Test Medicine", "status": status},
    )
    assert response.status_code == 201
    return response.json()


def schedule_payload(
    *,
    scheduled_time="08:00:00",
    recurrence_days=None,
    start_date="2026-01-05",
    end_date=None,
    is_active=True,
) -> dict:
    payload = {
        "scheduled_time": scheduled_time,
        "dose_quantity": "1.25",
        "dose_unit": "tablet",
        "recurrence_days": (
            recurrence_days
            if recurrence_days is not None
            else [
                "monday",
                "tuesday",
                "wednesday",
                "thursday",
                "friday",
                "saturday",
                "sunday",
            ]
        ),
        "start_date": start_date,
        "end_date": end_date,
    }
    if is_active is not None:
        payload["is_active"] = is_active
    return payload


def create_schedule(client, medication_id: int, **overrides) -> dict:
    response = client.post(
        f"/api/v1/medications/{medication_id}/schedules",
        json=schedule_payload(**overrides),
    )
    assert response.status_code == 201, response.text
    return response.json()


def create_profile_timezone(client, timezone_name: str) -> None:
    response = client.put(
        "/api/v1/profile",
        json={"timezone": timezone_name},
    )
    assert response.status_code == 201


def test_schedule_crud_and_deactivation_preserves_history(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    schedule = create_schedule(
        client,
        medication["id"],
        recurrence_days=["monday", "wednesday"],
    )
    schedule_id = schedule["id"]

    listed = client.get(f"/api/v1/medications/{medication['id']}/schedules")
    fetched = client.get(f"/api/v1/schedules/{schedule_id}")
    assert listed.status_code == 200
    assert len(listed.json()) == 1
    assert fetched.json()["recurrence_days"] == ["monday", "wednesday"]

    updated = client.put(
        f"/api/v1/schedules/{schedule_id}",
        json=schedule_payload(
            scheduled_time="20:00:00",
            recurrence_days=["friday"],
            start_date="2026-01-06",
            is_active=None,
        ),
    )
    assert updated.status_code == 200
    assert updated.json()["scheduled_time"] == "20:00:00"
    assert updated.json()["recurrence_days"] == ["friday"]

    deactivated = client.patch(
        f"/api/v1/schedules/{schedule_id}/status",
        json={"is_active": False},
    )
    assert deactivated.json()["is_active"] is False
    reactivated = client.patch(
        f"/api/v1/schedules/{schedule_id}/status",
        json={"is_active": True},
    )
    assert reactivated.json()["is_active"] is True

    generation = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-09", "end_date": "2026-01-09"},
    )
    assert generation.json()["created_count"] == 1

    deleted = client.delete(f"/api/v1/schedules/{schedule_id}")
    assert deleted.status_code == 204
    assert client.get(f"/api/v1/schedules/{schedule_id}").json()["is_active"] is False
    with session_factory() as session:
        assert (
            session.scalar(
                select(func.count())
                .select_from(DoseEvent)
                .where(DoseEvent.schedule_id == schedule_id)
            )
            == 1
        )


def test_schedule_without_history_can_be_deleted(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    schedule = create_schedule(client, medication["id"])

    assert client.delete(f"/api/v1/schedules/{schedule['id']}").status_code == 204
    assert client.get(f"/api/v1/schedules/{schedule['id']}").status_code == 404


def test_schedule_validation_and_medication_requirements(api_context) -> None:
    client, _ = api_context
    active = create_medication(client)

    invalid_time = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json=schedule_payload(scheduled_time="25:00:00"),
    )
    empty_days = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json=schedule_payload(recurrence_days=[]),
    )
    duplicate_days = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json=schedule_payload(recurrence_days=["monday", "monday"]),
    )
    invalid_day = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json=schedule_payload(recurrence_days=["funday"]),
    )
    nonpositive_dose = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json={**schedule_payload(), "dose_quantity": "0"},
    )
    reversed_dates = client.post(
        f"/api/v1/medications/{active['id']}/schedules",
        json=schedule_payload(start_date="2026-02-01", end_date="2026-01-01"),
    )

    assert invalid_time.status_code == 422
    assert empty_days.status_code == 422
    assert duplicate_days.status_code == 422
    assert invalid_day.status_code == 422
    assert nonpositive_dose.status_code == 422
    assert reversed_dates.status_code == 422
    assert client.get("/api/v1/medications/999/schedules").status_code == 404
    assert (
        client.post(
            "/api/v1/medications/999/schedules",
            json=schedule_payload(),
        ).status_code
        == 404
    )


@pytest.mark.parametrize("medication_status", ["completed", "discontinued"])
def test_terminal_medications_cannot_receive_schedules(
    api_context, medication_status
) -> None:
    client, _ = api_context
    medication = create_medication(client, status=medication_status)

    response = client.post(
        f"/api/v1/medications/{medication['id']}/schedules",
        json=schedule_payload(),
    )

    assert response.status_code == 409


def test_generation_obeys_weekdays_date_range_and_is_idempotent(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    for scheduled_time in ("08:00:00", "20:00:00"):
        create_schedule(
            client,
            medication["id"],
            scheduled_time=scheduled_time,
            recurrence_days=["monday", "wednesday", "friday"],
            start_date="2026-01-05",
            end_date="2026-01-09",
        )

    request = {"start_date": "2026-01-05", "end_date": "2026-01-09"}
    first = client.post("/api/v1/dose-events/generate", json=request)
    second = client.post("/api/v1/dose-events/generate", json=request)

    assert first.status_code == 200
    assert first.json()["created_count"] == 6
    assert second.json()["created_count"] == 0
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(DoseEvent)) == 6
        generated_dates = {
            event.scheduled_at.date()
            for event in session.scalars(select(DoseEvent)).all()
        }
    assert generated_dates == {
        date(2026, 1, 5),
        date(2026, 1, 7),
        date(2026, 1, 9),
    }


def test_generation_respects_schedule_start_and_end_dates(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    create_schedule(
        client,
        medication["id"],
        recurrence_days=["monday", "tuesday", "wednesday", "thursday", "friday"],
        start_date="2026-01-07",
        end_date="2026-01-08",
    )

    response = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-09"},
    )

    assert response.json()["created_count"] == 2
    with session_factory() as session:
        dates = {
            event.scheduled_at.date()
            for event in session.scalars(select(DoseEvent)).all()
        }
    assert dates == {date(2026, 1, 7), date(2026, 1, 8)}


def test_generation_ignores_inactive_schedules_and_medications(api_context) -> None:
    client, session_factory = api_context
    active_medication = create_medication(client)
    paused_medication = create_medication(client, status="paused")
    create_schedule(client, active_medication["id"])
    create_schedule(client, active_medication["id"], is_active=False)
    create_schedule(client, paused_medication["id"])

    response = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-05"},
    )

    assert response.json()["created_count"] == 1
    with session_factory() as session:
        event = session.scalar(select(DoseEvent))
        assert event.medication_id == active_medication["id"]


def test_timezone_conversion_and_dst_behavior(api_context) -> None:
    client, session_factory = api_context
    create_profile_timezone(client, "America/Los_Angeles")
    medication = create_medication(client)
    create_schedule(
        client,
        medication["id"],
        scheduled_time="08:30:00",
        recurrence_days=["monday"],
        start_date="2026-01-05",
    )

    generated = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-05"},
    )
    event = client.get("/api/v1/dose-events").json()[0]

    assert generated.json()["created_count"] == 1
    assert event["scheduled_time"] == "08:30:00"
    assert event["timezone"] == "America/Los_Angeles"
    assert datetime.fromisoformat(event["scheduled_at"]) == datetime(
        2026, 1, 5, 16, 30, tzinfo=timezone.utc
    )
    with session_factory() as session:
        stored = session.scalar(select(DoseEvent))
        assert stored.scheduled_at.tzinfo == timezone.utc

    fall_medication = create_medication(client)
    create_schedule(
        client,
        fall_medication["id"],
        scheduled_time="01:30:00",
        recurrence_days=["sunday"],
        start_date="2026-11-01",
    )
    fall = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-11-01", "end_date": "2026-11-01"},
    )
    assert fall.json()["created_count"] == 1
    fall_event = client.get(
        "/api/v1/dose-events",
        params={"date": "2026-11-01", "medication_id": fall_medication["id"]},
    ).json()[0]
    assert datetime.fromisoformat(fall_event["scheduled_at"]) == datetime(
        2026, 11, 1, 8, 30, tzinfo=timezone.utc
    )

    gap_medication = create_medication(client)
    create_schedule(
        client,
        gap_medication["id"],
        scheduled_time="02:30:00",
        recurrence_days=["sunday"],
        start_date="2026-03-08",
    )
    nonexistent = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-03-08", "end_date": "2026-03-08"},
    )
    assert nonexistent.status_code == 422


def test_generation_uses_utc_when_profile_timezone_is_not_configured(
    api_context,
) -> None:
    client, _ = api_context
    medication = create_medication(client)
    today_utc = datetime.now(timezone.utc).date()
    create_schedule(
        client,
        medication["id"],
        scheduled_time="10:00:00",
        recurrence_days=[today_utc.strftime("%A").lower()],
        start_date=today_utc.isoformat(),
    )

    response = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": today_utc.isoformat(), "end_date": today_utc.isoformat()},
    )
    today_events = client.get("/api/v1/dose-events/today")

    assert response.json()["created_count"] == 1
    assert today_events.json()[0]["timezone"] == "UTC"


def test_generation_validates_requested_range(api_context) -> None:
    client, _ = api_context
    assert (
        client.post(
            "/api/v1/dose-events/generate",
            json={"start_date": "2026-01-02", "end_date": "2026-01-01"},
        ).status_code
        == 422
    )
    assert (
        client.post(
            "/api/v1/dose-events/generate",
            json={"start_date": "2026-01-01", "end_date": "2027-01-02"},
        ).status_code
        == 422
    )


def test_concurrent_generation_is_idempotent(api_context) -> None:
    client, session_factory = api_context
    medication = create_medication(client)
    create_schedule(
        client,
        medication["id"],
        recurrence_days=["monday", "tuesday", "wednesday", "thursday", "friday"],
        start_date="2026-01-05",
    )
    request = DoseGenerationRequest(
        start_date=date(2026, 1, 5), end_date=date(2026, 1, 9)
    )

    def generate() -> int:
        with session_factory() as session:
            return generate_dose_events(session, request)

    with ThreadPoolExecutor(max_workers=2) as pool:
        counts = list(pool.map(lambda _: generate(), range(2)))

    assert sum(counts) == 5
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(DoseEvent)) == 5


def test_dose_status_updates_correction_and_timestamp_rules(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    stock = client.post(
        f"/api/v1/medications/{medication['id']}/stock/transactions",
        json={
            "transaction_type": "initial_stock",
            "quantity": "10",
            "quantity_unit": "tablet",
        },
    )
    assert stock.status_code == 201
    create_schedule(
        client,
        medication["id"],
        recurrence_days=["monday"],
        start_date="2026-01-05",
    )
    client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-05"},
    )
    event = client.get("/api/v1/dose-events").json()[0]
    event_id = event["id"]

    taken = client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={"status": "taken"},
    )
    actual_taken_at = datetime.fromisoformat(taken.json()["actual_taken_at"])
    assert taken.json()["status"] == "taken"
    assert actual_taken_at.tzinfo == timezone.utc

    unchanged = client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={"status": "taken"},
    )
    assert unchanged.json()["actual_taken_at"] == taken.json()["actual_taken_at"]

    skipped = client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={"status": "skipped"},
    )
    assert skipped.json()["status"] == "skipped"
    assert skipped.json()["actual_taken_at"] is None

    missed = client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={"status": "missed"},
    )
    assert missed.json()["status"] == "missed"
    assert missed.json()["actual_taken_at"] is None

    corrected_time = datetime(2026, 1, 5, 10, 15, tzinfo=timezone.utc)
    corrected = client.patch(
        f"/api/v1/dose-events/{event_id}/status",
        json={
            "status": "taken",
            "actual_taken_at": corrected_time.isoformat(),
        },
    )
    assert corrected.json()["status"] == "taken"
    assert datetime.fromisoformat(corrected.json()["actual_taken_at"]) == corrected_time
    assert client.get(f"/api/v1/dose-events/{event_id}").status_code == 200


def test_dose_event_validation_and_missing_ids(api_context) -> None:
    client, _ = api_context
    medication = create_medication(client)
    create_schedule(client, medication["id"], recurrence_days=["monday"])
    client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": "2026-01-05", "end_date": "2026-01-05"},
    )
    event = client.get("/api/v1/dose-events").json()[0]

    assert client.get("/api/v1/dose-events/999").status_code == 404
    assert (
        client.patch(
            "/api/v1/dose-events/999/status",
            json={"status": "taken"},
        ).status_code
        == 404
    )
    assert (
        client.patch(
            f"/api/v1/dose-events/{event['id']}/status",
            json={
                "status": "taken",
                "actual_taken_at": "2026-01-05T10:00:00",
            },
        ).status_code
        == 422
    )
    assert (
        client.patch(
            f"/api/v1/dose-events/{event['id']}/status",
            json={"status": "skipped", "actual_taken_at": "2026-01-05T10:00:00Z"},
        ).status_code
        == 422
    )
    future = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    assert (
        client.patch(
            f"/api/v1/dose-events/{event['id']}/status",
            json={"status": "taken", "actual_taken_at": future},
        ).status_code
        == 422
    )


def test_dose_event_filtering_and_today_uses_profile_timezone(api_context) -> None:
    client, _ = api_context
    create_profile_timezone(client, "Asia/Tokyo")
    medication = create_medication(client)
    today = datetime.now(ZoneInfo("Asia/Tokyo")).date()
    weekday = today.strftime("%A").lower()
    create_schedule(
        client,
        medication["id"],
        scheduled_time="00:30:00",
        recurrence_days=[weekday],
        start_date=today.isoformat(),
    )
    generated = client.post(
        "/api/v1/dose-events/generate",
        json={"start_date": today.isoformat(), "end_date": today.isoformat()},
    )
    assert generated.json()["created_count"] == 1

    today_events = client.get("/api/v1/dose-events/today")
    by_date = client.get("/api/v1/dose-events", params={"date": today.isoformat()})
    by_status = client.get("/api/v1/dose-events", params={"status": "scheduled"})
    by_medication = client.get(
        "/api/v1/dose-events",
        params={"medication_id": medication["id"]},
    )

    assert len(today_events.json()) == 1
    assert today_events.json()[0]["timezone"] == "Asia/Tokyo"
    assert today_events.json()[0]["scheduled_time"] == "00:30:00"
    assert len(by_date.json()) == 1
    assert len(by_status.json()) == 1
    assert len(by_medication.json()) == 1
    assert (
        client.get(
            "/api/v1/dose-events",
            params={"start_date": "2026-02-02", "end_date": "2026-02-01"},
        ).status_code
        == 422
    )


def test_schedule_and_dose_endpoints_are_in_openapi(api_context) -> None:
    client, _ = api_context
    assert client.get("/docs").status_code == 200
    paths = client.get("/openapi.json").json()["paths"]
    assert "/api/v1/medications/{medication_id}/schedules" in paths
    assert "/api/v1/schedules/{schedule_id}" in paths
    assert "/api/v1/dose-events/generate" in paths
    assert "/api/v1/dose-events/today" in paths
    assert "/api/v1/dose-events/{event_id}/status" in paths

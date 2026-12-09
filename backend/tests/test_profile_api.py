from datetime import date, datetime
from zoneinfo import ZoneInfo

from sqlalchemy import func, select

from app.models import Allergy, Condition, Profile


def test_profile_get_does_not_create_missing_profile(api_context) -> None:
    client, session_factory = api_context

    response = client.get("/api/v1/profile")

    assert response.status_code == 404
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Profile)) == 0


def test_profile_can_be_created_retrieved_and_updated(api_context) -> None:
    client, session_factory = api_context
    initial = {
        "full_name": "Test Profile",
        "date_of_birth": "1990-04-15",
        "sex": "unspecified",
        "timezone": "America/Los_Angeles",
    }

    created = client.put("/api/v1/profile", json=initial)
    assert created.status_code == 201
    created_data = created.json()
    assert created_data["id"] == 1
    assert created_data["age"] == (
        datetime.now(ZoneInfo("America/Los_Angeles")).date().year
        - 1990
        - (
            (datetime.now(ZoneInfo("America/Los_Angeles")).date().month,
             datetime.now(ZoneInfo("America/Los_Angeles")).date().day)
            < (4, 15)
        )
    )

    retrieved = client.get("/api/v1/profile")
    assert retrieved.status_code == 200
    assert retrieved.json()["full_name"] == "Test Profile"

    changed = {**initial, "full_name": "Updated Test Profile"}
    updated = client.put("/api/v1/profile", json=changed)
    assert updated.status_code == 200
    assert updated.json()["created_at"] == created_data["created_at"]
    assert updated.json()["updated_at"] >= created_data["updated_at"]

    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Profile)) == 1


def test_profile_rejects_future_birth_date_and_unknown_timezone(api_context) -> None:
    client, _ = api_context
    future = date(date.today().year + 1, 1, 1).isoformat()

    assert (
        client.put(
            "/api/v1/profile",
            json={"date_of_birth": future, "timezone": "UTC"},
        ).status_code
        == 422
    )
    assert (
        client.put(
            "/api/v1/profile",
            json={"date_of_birth": "not-a-date", "timezone": "UTC"},
        ).status_code
        == 422
    )
    assert (
        client.put(
            "/api/v1/profile",
            json={"date_of_birth": None, "timezone": "Not/A_Timezone"},
        ).status_code
        == 422
    )


def test_allergy_crud_and_case_insensitive_duplicate_prevention(api_context) -> None:
    client, session_factory = api_context
    payload = {
        "name": "  Example Allergy ",
        "reaction": "Rash",
        "severity": "moderate",
        "notes": "Test record",
    }

    created = client.post("/api/v1/profile/allergies", json=payload)
    assert created.status_code == 201
    allergy = created.json()
    assert allergy["name"] == "Example Allergy"
    assert client.get("/api/v1/profile/allergies").json()[0]["id"] == allergy["id"]

    duplicate = client.post(
        "/api/v1/profile/allergies",
        json={**payload, "name": "example allergy"},
    )
    assert duplicate.status_code == 409

    changed = client.put(
        f"/api/v1/profile/allergies/{allergy['id']}",
        json={**payload, "name": "Example Allergy", "severity": "severe"},
    )
    assert changed.status_code == 200
    assert changed.json()["severity"] == "severe"

    assert client.delete(
        f"/api/v1/profile/allergies/{allergy['id']}"
    ).status_code == 204
    assert client.get("/api/v1/profile/allergies").json() == []
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Allergy)) == 0


def test_allergy_validates_fields_and_missing_ids(api_context) -> None:
    client, _ = api_context

    assert client.post("/api/v1/profile/allergies", json={"name": " "}).status_code == 422
    assert (
        client.post(
            "/api/v1/profile/allergies",
            json={"name": "Example", "severity": "critical"},
        ).status_code
        == 422
    )
    assert (
        client.put(
            "/api/v1/profile/allergies/404",
            json={"name": "Example"},
        ).status_code
        == 404
    )
    assert client.delete("/api/v1/profile/allergies/404").status_code == 404


def test_condition_crud_and_case_insensitive_duplicate_prevention(
    api_context,
) -> None:
    client, session_factory = api_context
    payload = {
        "name": "Example Condition",
        "notes": "Test record",
        "diagnosed_date": "2020-05-10",
    }

    created = client.post("/api/v1/profile/conditions", json=payload)
    assert created.status_code == 201
    condition = created.json()
    assert client.get("/api/v1/profile/conditions").json()[0]["id"] == condition["id"]

    duplicate = client.post(
        "/api/v1/profile/conditions",
        json={**payload, "name": "example condition"},
    )
    assert duplicate.status_code == 409

    changed = client.put(
        f"/api/v1/profile/conditions/{condition['id']}",
        json={**payload, "name": "Updated Condition"},
    )
    assert changed.status_code == 200
    assert changed.json()["name"] == "Updated Condition"

    assert client.delete(
        f"/api/v1/profile/conditions/{condition['id']}"
    ).status_code == 204
    assert client.get("/api/v1/profile/conditions").json() == []
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Condition)) == 0


def test_condition_validation_and_missing_ids(api_context) -> None:
    client, _ = api_context

    assert client.post("/api/v1/profile/conditions", json={"name": ""}).status_code == 422
    assert (
        client.post(
            "/api/v1/profile/conditions",
            json={"name": "Example", "diagnosed_date": "invalid-date"},
        ).status_code
        == 422
    )
    assert (
        client.put(
            "/api/v1/profile/conditions/404",
            json={"name": "Example"},
        ).status_code
        == 404
    )
    assert client.delete("/api/v1/profile/conditions/404").status_code == 404


def test_openapi_documents_profile_endpoints(api_context) -> None:
    client, _ = api_context

    assert client.get("/docs").status_code == 200
    openapi = client.get("/openapi.json").json()
    paths = openapi["paths"]
    assert "/api/v1/profile" in paths
    assert "/api/v1/profile/allergies" in paths
    assert "/api/v1/profile/conditions" in paths

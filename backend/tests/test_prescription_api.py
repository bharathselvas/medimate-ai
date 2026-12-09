import asyncio
import io
import re
import stat
from datetime import date
from types import SimpleNamespace

import pytest
from google.genai.errors import ClientError
from PIL import Image
from sqlalchemy import event, func, select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models import Medication, Prescription, PrescriptionExtraction
from app.schemas.prescription import (
    PrescriptionExtraction as ExtractionSchema,
    PrescriptionMedicineExtraction,
)
from app.services.errors import (
    GeminiAuthenticationError,
    GeminiConfigurationError,
    GeminiInvalidResponseError,
    GeminiRateLimitError,
    GeminiUnavailableError,
    GeminiTimeoutError,
)
from app.services.gemini import GeminiService
from app.api.v1.prescriptions import get_gemini_service


def image_bytes(image_format: str = "JPEG") -> bytes:
    buffer = io.BytesIO()
    Image.new("RGB", (4, 4), color="white").save(buffer, format=image_format)
    return buffer.getvalue()


def upload(client, *, image_format="JPEG", client_mime="image/jpeg"):
    extension = {"JPEG": "jpg", "PNG": "png", "WEBP": "webp"}.get(
        image_format, "img"
    )
    return client.post(
        "/api/v1/prescriptions",
        files={
            "file": (
                f"rx.{extension}",
                image_bytes(image_format),
                client_mime,
            )
        },
    )


class FakeGeminiService:
    model_name = "test-model"

    def __init__(self, extraction=None, error=None):
        self.extraction = extraction
        self.error = error
        self.calls = []

    async def extract_prescription(self, image, mime_type):
        self.calls.append((image, mime_type))
        if self.error is not None:
            raise self.error
        return self.extraction


def sample_extraction() -> ExtractionSchema:
    return ExtractionSchema(
        raw_text="Example Clinic\nExample medicine, 500 mg",
        doctor_name="Example Clinician",
        prescription_date=date(2026, 12, 1),
        healthcare_facility="Example Clinic",
        medicines=[
            PrescriptionMedicineExtraction(
                medicine_name="Uncertain name",
                strength="500 mg",
                ambiguous_fields=["medicine_name"],
            ),
            PrescriptionMedicineExtraction(
                medicine_name="Example medicine",
                generic_name=None,
                active_ingredients=None,
                strength="250 mg",
                dosage="1",
                dosage_unit="capsule",
                route="oral",
                frequency=None,
                duration_days=5,
                instructions="Take with water",
            ),
        ],
    )


def install_fake_service(client, fake_service) -> None:
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service


def test_upload_accepts_supported_image_formats_and_uses_private_uuid_paths(
    api_context,
) -> None:
    client, session_factory = api_context
    for image_format, mime_type, extension in (
        ("JPEG", "text/plain", ".jpg"),
        ("PNG", "image/jpeg", ".png"),
        ("WEBP", "application/octet-stream", ".webp"),
    ):
        response = upload(
            client,
            image_format=image_format,
            client_mime=mime_type,
        )
        assert response.status_code == 201, response.text
        payload = response.json()
        assert payload["status"] == "pending_review"
        assert payload["extraction_status"] == "not_started"
        assert payload["uploaded_at"]

        with session_factory() as session:
            prescription = session.get(Prescription, payload["id"])
            assert prescription is not None
            image_path = prescription.original_image_path
            assert prescription.original_filename.endswith(
                {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp"}[image_format]
            )
        path = client.app.state.settings.data_directory / "prescriptions" / "images"
        stored = list(path.iterdir())
        assert len(stored) == payload["id"]
        image_file = next(file for file in stored if file.name.endswith(extension))
        assert re.fullmatch(r"[0-9a-f]{32}" + re.escape(extension), image_file.name)
        assert str(image_file) == image_path
        assert stat.S_IMODE(image_file.stat().st_mode) == 0o600
        assert stat.S_IMODE(path.stat().st_mode) == 0o700


def test_upload_rejects_bad_formats_malformed_and_oversized_images(api_context) -> None:
    client, session_factory = api_context
    unsupported = upload(client, image_format="GIF", client_mime="image/gif")
    malformed = client.post(
        "/api/v1/prescriptions",
        files={"file": ("bad.jpg", b"not actually a jpeg", "image/jpeg")},
    )
    oversized = client.post(
        "/api/v1/prescriptions",
        files={
            "file": (
                "oversized.jpg",
                b"x" * (10 * 1024 * 1024 + 1),
                "image/jpeg",
            )
        },
    )
    assert unsupported.status_code == 422
    assert malformed.status_code == 422
    assert oversized.status_code == 422
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Prescription)) == 0


def test_upload_database_failure_removes_stored_image(api_context) -> None:
    client, session_factory = api_context

    @event.listens_for(Session, "before_commit", once=True)
    def fail_prescription_commit(session):
        if any(isinstance(obj, Prescription) for obj in session.new):
            raise RuntimeError("database write failure")

    response = upload(client)
    assert response.status_code == 500
    image_directory = (
        client.app.state.settings.data_directory
        / "prescriptions"
        / "images"
    )
    assert list(image_directory.iterdir()) == []
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Prescription)) == 0


def test_extraction_requires_gemini_key_without_blocking_startup(api_context) -> None:
    client, session_factory = api_context
    assert client.get("/health").status_code == 200
    prescription = upload(client).json()

    response = client.post(
        f"/api/v1/prescriptions/{prescription['id']}/extract"
    )
    assert response.status_code == 503
    assert response.json()["error"]["code"] == "gemini_not_configured"
    assert "GEMINI_API_KEY" in response.json()["error"]["message"]
    assert "api-key" not in response.text.lower()
    with session_factory() as session:
        stored = session.get(Prescription, prescription["id"])
        assert stored.extraction_status == "failed"
        assert session.scalar(
            select(func.count()).select_from(PrescriptionExtraction)
        ) == 1


def test_placeholder_key_is_treated_as_missing() -> None:
    service = GeminiService(
        Settings(
            _env_file=None,
            gemini_api_key="your-gemini-api-key",
        )
    )
    with pytest.raises(GeminiConfigurationError):
        asyncio.run(service.extract_prescription(image_bytes(), "image/jpeg"))


def test_real_gemini_service_sends_image_and_validates_json() -> None:
    expected = sample_extraction()
    requests = []

    class FakeModels:
        async def generate_content(self, **kwargs):
            requests.append(kwargs)
            return SimpleNamespace(
                text=expected.model_dump_json(),
                parsed=None,
            )

    service = GeminiService(
        Settings(
            _env_file=None,
            gemini_api_key="test-secret",
            gemini_request_timeout_seconds=1,
        )
    )
    service._async_client = SimpleNamespace(models=FakeModels())
    source = image_bytes("PNG")

    result = asyncio.run(service.extract_prescription(source, "image/png"))

    assert result.medicines[0].medicine_name is None
    assert "medicine_name" in result.medicines[0].ambiguous_fields
    request = requests[0]
    assert request["model"] == "gemini-3.5-flash-lite"
    assert request["config"].response_mime_type == "application/json"
    part = request["contents"][1]
    assert part.inline_data.mime_type == "image/png"
    assert part.inline_data.data == source


def test_gemini_rate_limits_are_not_retried_or_disclosed() -> None:
    calls = 0

    class FakeModels:
        async def generate_content(self, **_):
            nonlocal calls
            calls += 1
            raise ClientError(
                429,
                {
                    "error": {
                        "message": "test-secret quota detail",
                        "status": "RESOURCE_EXHAUSTED",
                    }
                },
            )

    service = GeminiService(
        Settings(_env_file=None, gemini_api_key="test-secret")
    )
    service._async_client = SimpleNamespace(models=FakeModels())
    with pytest.raises(GeminiRateLimitError) as error:
        asyncio.run(service.extract_prescription(image_bytes(), "image/jpeg"))
    assert calls == 1
    assert "test-secret" not in str(error.value)


@pytest.mark.parametrize(
    ("status_code", "expected_error", "expected_calls"),
    [
        (403, GeminiAuthenticationError, 1),
        (503, GeminiUnavailableError, 2),
    ],
)
def test_gemini_authentication_and_transient_errors(
    status_code, expected_error, expected_calls
) -> None:
    calls = 0

    class FakeModels:
        async def generate_content(self, **_):
            nonlocal calls
            calls += 1
            raise ClientError(
                status_code,
                {"error": {"message": "provider details", "status": "FAILED"}},
            )

    service = GeminiService(
        Settings(_env_file=None, gemini_api_key="test-secret")
    )
    service._async_client = SimpleNamespace(models=FakeModels())
    with pytest.raises(expected_error):
        asyncio.run(service.extract_prescription(image_bytes(), "image/jpeg"))
    assert calls == expected_calls


def test_gemini_timeout_uses_only_bounded_retries() -> None:
    calls = 0

    class FakeModels:
        async def generate_content(self, **_):
            nonlocal calls
            calls += 1
            await asyncio.sleep(0.1)

    service = GeminiService(
        Settings(
            _env_file=None,
            gemini_api_key="test-secret",
            gemini_request_timeout_seconds=0.05,
        )
    )
    service._async_client = SimpleNamespace(models=FakeModels())
    with pytest.raises(GeminiTimeoutError):
        asyncio.run(service.extract_prescription(image_bytes(), "image/jpeg"))
    assert calls == 2


def test_malformed_gemini_output_is_rejected() -> None:
    with pytest.raises(GeminiInvalidResponseError):
        GeminiService._validate_response(
            SimpleNamespace(text='{"medicines":[{"duration_days":-4}]}')
        )


def test_extraction_review_confirmation_and_retry_are_idempotent(
    api_context,
) -> None:
    client, session_factory = api_context
    fake = FakeGeminiService(extraction=sample_extraction())
    install_fake_service(client, fake)
    uploaded = upload(client, image_format="JPEG", client_mime="image/png")
    prescription_id = uploaded.json()["id"]

    extracted = client.post(
        f"/api/v1/prescriptions/{prescription_id}/extract"
    )
    assert extracted.status_code == 200, extracted.text
    payload = extracted.json()
    assert payload["extraction_status"] == "completed"
    assert payload["doctor_name"] == "Example Clinician"
    assert payload["prescription_date"] == "2026-12-01"
    assert payload["extracted_text"].startswith("Example Clinic")
    assert len(payload["items"]) == 2
    assert payload["items"][0]["medicine_name"] is None
    assert payload["items"][0]["ambiguous_fields"] == ["medicine_name"]
    assert payload["items"][0]["verification_status"] == "needs_review"
    assert fake.calls[0][1] == "image/jpeg"
    assert fake.calls[0][0] == image_bytes("JPEG")

    repeated = client.post(
        f"/api/v1/prescriptions/{prescription_id}/extract"
    )
    assert repeated.status_code == 200
    assert len(fake.calls) == 1

    blocked = client.post(
        f"/api/v1/prescriptions/{prescription_id}/confirm"
    )
    assert blocked.status_code == 409
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Medication)) == 0

    first_item_id, second_item_id = [
        item["id"] for item in payload["items"]
    ]
    corrected = client.put(
        f"/api/v1/prescriptions/{prescription_id}/items/{first_item_id}",
        json={
            "medicine_name": "Corrected medicine",
            "ambiguous_fields": [],
            "verification_status": "verified",
        },
    )
    rejected = client.put(
        f"/api/v1/prescriptions/{prescription_id}/items/{second_item_id}",
        json={"verification_status": "rejected"},
    )
    assert corrected.status_code == 200
    assert corrected.json()["user_corrected"] is True
    assert corrected.json()["medicine_name"] == "Corrected medicine"
    assert rejected.status_code == 200

    confirmed = client.post(
        f"/api/v1/prescriptions/{prescription_id}/confirm"
    )
    assert confirmed.status_code == 200, confirmed.text
    assert confirmed.json()["status"] == "confirmed"
    assert confirmed.json()["items"][0]["medication_id"] is not None
    assert confirmed.json()["items"][1]["medication_id"] is None
    medication_id = confirmed.json()["items"][0]["medication_id"]
    medication = client.get(
        f"/api/v1/medications/{medication_id}"
    ).json()
    assert medication["medicine_name"] == "Corrected medicine"
    assert medication["dosage"] is None
    assert medication["status"] == "active"
    assert medication["start_date"] is None

    repeated_confirmation = client.post(
        f"/api/v1/prescriptions/{prescription_id}/confirm"
    )
    assert repeated_confirmation.status_code == 200
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Medication)) == 1
        assert session.scalar(
            select(func.count()).select_from(PrescriptionExtraction)
        ) == 1


def test_reject_prescription_prevents_medication_creation(api_context) -> None:
    client, session_factory = api_context
    fake = FakeGeminiService(extraction=sample_extraction())
    install_fake_service(client, fake)
    prescription_id = upload(client).json()["id"]
    assert (
        client.post(
            f"/api/v1/prescriptions/{prescription_id}/extract"
        ).status_code
        == 200
    )
    rejected = client.post(
        f"/api/v1/prescriptions/{prescription_id}/reject"
    )
    assert rejected.status_code == 200
    assert rejected.json()["status"] == "rejected"
    assert all(
        item["verification_status"] == "rejected"
        for item in rejected.json()["items"]
    )
    assert (
        client.post(
            f"/api/v1/prescriptions/{prescription_id}/confirm"
        ).status_code
        == 409
    )
    with session_factory() as session:
        assert session.scalar(select(func.count()).select_from(Medication)) == 0


def test_confirmation_database_failure_rolls_back_all_changes(api_context) -> None:
    client, session_factory = api_context
    fake = FakeGeminiService(extraction=sample_extraction())
    install_fake_service(client, fake)
    prescription_id = upload(client).json()["id"]
    extracted = client.post(
        f"/api/v1/prescriptions/{prescription_id}/extract"
    ).json()
    item_id = extracted["items"][0]["id"]
    assert client.put(
        f"/api/v1/prescriptions/{prescription_id}/items/{item_id}",
        json={
            "medicine_name": "Reviewed medicine",
            "ambiguous_fields": [],
            "verification_status": "verified",
        },
    ).status_code == 200
    assert client.put(
        f"/api/v1/prescriptions/{prescription_id}/items/{extracted['items'][1]['id']}",
        json={"verification_status": "rejected"},
    ).status_code == 200

    @event.listens_for(Session, "before_flush", once=True)
    def fail_medication_insert(session, *_):
        if any(isinstance(obj, Medication) for obj in session.new):
            raise RuntimeError("simulated medication insert failure")

    response = client.post(
        f"/api/v1/prescriptions/{prescription_id}/confirm"
    )
    assert response.status_code == 500
    with session_factory() as session:
        assert session.get(Prescription, prescription_id).status == "pending_review"
        assert session.scalar(select(func.count()).select_from(Medication)) == 0


def test_provider_failure_is_safe_and_recorded(api_context) -> None:
    client, session_factory = api_context
    fake = FakeGeminiService(
        error=GeminiRateLimitError("safe rate limit message")
    )
    install_fake_service(client, fake)
    prescription_id = upload(client).json()["id"]

    response = client.post(
        f"/api/v1/prescriptions/{prescription_id}/extract"
    )
    assert response.status_code == 429
    assert "test-secret" not in response.text
    with session_factory() as session:
        prescription = session.get(Prescription, prescription_id)
        attempt = session.scalar(select(PrescriptionExtraction))
        assert prescription.extraction_status == "failed"
        assert attempt.status == "failed"
        assert attempt.error_code == "gemini_rate_limited"


def test_prescription_list_and_nonexistent_ids(api_context) -> None:
    client, _ = api_context
    prescription = upload(client).json()
    listed = client.get("/api/v1/prescriptions")
    assert listed.status_code == 200
    assert listed.json()[0]["id"] == prescription["id"]
    assert listed.json()[0]["item_count"] == 0
    assert client.get("/api/v1/prescriptions/999").status_code == 404
    assert (
        client.post("/api/v1/prescriptions/999/extract").status_code
        == 404
    )

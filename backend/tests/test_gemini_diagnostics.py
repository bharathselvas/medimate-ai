from types import SimpleNamespace

from google.genai import errors
from pydantic import SecretStr

from app.config import Settings
from app.schemas.prescription import PrescriptionExtraction
from app.services.gemini import (
    GeminiService,
    _gemini_prescription_schema,
)
from scripts.check_gemini import _safe_provider_message


def test_gemini_prescription_schema_omits_unsupported_constraints():
    schema = _gemini_prescription_schema()
    unsupported = {
        "additionalProperties",
        "maxItems",
        "maxLength",
        "maxProperties",
        "maximum",
        "minItems",
        "minLength",
        "minProperties",
        "minimum",
        "multipleOf",
    }

    def check(value):
        if isinstance(value, dict):
            assert unsupported.isdisjoint(value)
            for child in value.values():
                check(child)
        elif isinstance(value, list):
            for child in value:
                check(child)

    check(schema)
    assert PrescriptionExtraction.model_validate(
        {"raw_text": "", "medicines": []}
    ).medicines == []


def test_shared_client_uses_gemini_developer_api_version(monkeypatch):
    captured = {}
    fake_async_client = SimpleNamespace()
    fake_client = SimpleNamespace(
        aio=fake_async_client,
        close=lambda: None,
    )

    def create_client(**kwargs):
        captured.update(kwargs)
        return fake_client

    monkeypatch.setattr("app.services.gemini.genai.Client", create_client)
    service = GeminiService(
        Settings(_env_file=None, gemini_api_key=SecretStr("not-a-real-key"))
    )
    service._create_client("not-a-real-key")
    assert captured["http_options"].api_version == "v1beta"
    assert service._async_client is fake_async_client


def test_diagnostic_provider_message_redacts_credentials():
    error = errors.ClientError(
        403,
        {
            "error": {
                "message": "API key: secret-value was rejected",
                "status": "PERMISSION_DENIED",
            }
        },
    )
    message = _safe_provider_message(error, "secret-value")
    assert "secret-value" not in message
    assert "[redacted]" in message

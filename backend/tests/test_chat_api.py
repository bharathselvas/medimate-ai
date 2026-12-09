import asyncio
from datetime import date
from types import SimpleNamespace
from uuid import uuid4

from fastapi.testclient import TestClient
from google.genai.errors import ClientError
from pydantic import SecretStr
import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import sessionmaker

from app.api.dependencies import get_knowledge_retrieval_service
from app.api.v1.prescriptions import get_gemini_service
from app.config import Settings
from app.database.session import create_database_engine
from app.models import (
    Allergy,
    ChatMessage,
    Condition,
    Medication,
    Prescription,
    PrescriptionItem,
    Profile,
)
from app.schemas.chat import ChatSourceReference
from app.services.errors import (
    GeminiAuthenticationError,
    GeminiInvalidResponseError,
    GeminiRateLimitError,
    GeminiTimeoutError,
    GeminiUnavailableError,
    KnowledgeVectorStoreError,
)
from app.services.chat import ChatRateLimiter
from app.services.gemini import GeminiService
from app.services.knowledge_retrieval import (
    KnowledgeRetrievalResult,
    RetrievedChunk,
)


class FakeChatService:
    model_name = "test-model"

    def __init__(self, response="A general informational reply", error=None):
        self.response = response
        self.error = error
        self.calls = []

    async def generate_chat_response(
        self,
        message,
        context,
        history,
        *,
        knowledge_context="",
        knowledge_retrieval_performed=False,
    ):
        self.calls.append(
            (
                message,
                context,
                history,
                knowledge_context,
                knowledge_retrieval_performed,
            )
        )
        if self.error is not None:
            raise self.error
        return self.response


class FakeRetrievalService:
    def __init__(self, result=None, error=None):
        self.result = result or KnowledgeRetrievalResult(performed=False, chunks=[])
        self.error = error
        self.calls = []

    async def retrieve(self, db, query):
        self.calls.append(query)
        if self.error is not None:
            raise self.error
        return self.result


def new_session(client: TestClient) -> int:
    response = client.post(
        "/api/v1/chat/sessions",
        json={"title": "Medication questions"},
    )
    assert response.status_code == 201
    return response.json()["id"]


def test_chat_session_crud_and_message_history(api_context):
    client, factory = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service

    response = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "What is my medication record?"},
    )
    assert response.status_code == 200
    assert response.json()["assistant_message"]["content"].startswith(
        fake_service.response
    )
    assert (
        "No relevant indexed medical source"
        in response.json()["assistant_message"]["content"]
    )
    assert len(fake_service.calls) == 1

    listing = client.get("/api/v1/chat/sessions")
    assert listing.json()[0]["message_count"] == 2
    details = client.get(f"/api/v1/chat/sessions/{session_id}")
    assert [message["role"] for message in details.json()["messages"]] == [
        "user",
        "assistant",
    ]
    assert client.get(f"/api/v1/chat/sessions/{session_id}/messages").status_code == 200
    with factory() as db:
        assert db.scalar(select(func.count(ChatMessage.id))) == 2

    assert client.delete(f"/api/v1/chat/sessions/{session_id}").status_code == 204
    assert client.get(f"/api/v1/chat/sessions/{session_id}").status_code == 404
    with factory() as db:
        assert db.scalar(select(func.count(ChatMessage.id))) == 0


def test_context_includes_relevant_records_and_excludes_unconfirmed_prescriptions(
    api_context,
):
    client, factory = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    with factory() as db:
        db.add(
            Medication(
                medicine_name="Recorded Tablet",
                generic_name="Example generic",
                strength="10 mg",
                dosage=1,
                dosage_unit="tablet",
                route="oral",
                frequency="once daily",
                status="active",
            )
        )
        db.add(Allergy(name="Recorded allergy", reaction="rash", severity="moderate"))
        db.add(Condition(name="Recorded condition", notes="User note"))
        pending = Prescription(
            original_image_path="/private/never-send-this.jpg",
            original_filename="local-image.jpg",
            status="pending_review",
        )
        rejected = Prescription(
            original_image_path="/private/rejected.jpg",
            original_filename="rejected.jpg",
            status="rejected",
        )
        db.add_all([pending, rejected])
        confirmed = Prescription(
            original_image_path="/private/confirmed.jpg",
            original_filename="confirmed.jpg",
            status="confirmed",
        )
        db.add(confirmed)
        db.flush()
        pending_item = PrescriptionItem(
            prescription_id=pending.id,
            medicine_name="Unreviewed extract",
            verification_status="needs_review",
        )
        rejected_item = PrescriptionItem(
            prescription_id=rejected.id,
            medicine_name="Rejected extract",
            verification_status="rejected",
        )
        confirmed_item = PrescriptionItem(
            prescription_id=confirmed.id,
            medicine_name="Confirmed record",
            verification_status="verified",
        )
        db.add_all([pending_item, rejected_item, confirmed_item])
        db.flush()
        db.add(
            Medication(
                prescription_item_id=confirmed_item.id,
                medicine_name="Confirmed record",
                dosage_unit="tablet",
                route="oral",
                frequency="once daily",
                status="active",
            )
        )
        db.add(
            Profile(
                id=1,
                date_of_birth=date(1990, 1, 1),
                timezone="America/Los_Angeles",
            )
        )
        db.commit()

    response = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "Can you explain my medication and allergy records?"},
    )
    assert response.status_code == 200, response.text
    context = fake_service.calls[0][1]
    assert "Recorded Tablet" in context
    assert "Recorded allergy" in context
    assert "Recorded condition" in context
    assert "Confirmed record" in context
    assert "Unreviewed extract" not in context
    assert "Rejected extract" not in context
    assert "/private/" not in context
    assert response.json()["context_used"] == [
        "medications",
        "allergies",
        "conditions",
    ]
    assert "Profile" not in context


def test_history_order_and_idempotent_request(api_context):
    client, _ = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    request_id = str(uuid4())
    first = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "First question", "client_request_id": request_id},
    )
    assert first.status_code == 200
    repeated = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "First question", "client_request_id": request_id},
    )
    assert repeated.status_code == 200
    assert len(fake_service.calls) == 1

    second = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "Second question"},
    )
    assert second.status_code == 200
    history = fake_service.calls[1][2]
    assert history == [
        ("user", "First question"),
        ("assistant", "A general informational reply"),
    ]


def test_chat_uses_retrieved_context_and_persists_source_references(api_context):
    client, factory = api_context
    session_id = new_session(client)
    source = ChatSourceReference(
        citation_id="1",
        document_id="medical-doc-1",
        title="Acetaminophen: MedlinePlus Drug Information",
        source_name="MedlinePlus, U.S. National Library of Medicine",
        source_url="https://medlineplus.gov/druginfo/meds/a681004.html",
        jurisdiction="United States",
        publication_date=date(2025, 1, 1),
        chunk_id="chunk-1",
        similarity_score=0.82,
        cosine_distance=0.18,
    )
    retrieval = FakeRetrievalService(
        KnowledgeRetrievalResult(
            performed=True,
            chunks=[
                RetrievedChunk(
                    text="Acetaminophen is used to relieve pain and reduce fever.",
                    source=source,
                )
            ],
        )
    )
    fake_service = FakeChatService(
        response=(
            "Acetaminophen is used to relieve pain and reduce fever. "
            "[1] [9] https://fabricated.example"
        )
    )
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    client.app.dependency_overrides[get_knowledge_retrieval_service] = lambda: retrieval
    request_id = str(uuid4())
    path = f"/api/v1/chat/sessions/{session_id}/messages"
    response = client.post(
        path,
        json={
            "content": "What is acetaminophen used for?",
            "client_request_id": request_id,
        },
    )

    assert response.status_code == 200, response.text
    body = response.json()
    assert body["rag_performed"] is True
    assert body["knowledge_found"] is True
    assert body["sources"] == [source.model_dump(mode="json")]
    assert body["assistant_message"]["sources"] == body["sources"]
    assert "[1]" in body["assistant_message"]["content"]
    assert "[9]" not in body["assistant_message"]["content"]
    assert "https://" not in body["assistant_message"]["content"]
    assert "Acetaminophen is used to relieve pain" in fake_service.calls[0][3]
    assert fake_service.calls[0][4] is True

    repeated = client.post(
        path,
        json={
            "content": "What is acetaminophen used for?",
            "client_request_id": request_id,
        },
    )
    assert repeated.status_code == 200
    assert repeated.json()["sources"] == body["sources"]
    assert retrieval.calls == ["What is acetaminophen used for?"]
    assert len(fake_service.calls) == 1

    engine = factory.kw["bind"]
    database_url = str(engine.url)
    engine.dispose()
    restarted_engine = create_database_engine(database_url)
    restarted_sessions = sessionmaker(
        bind=restarted_engine,
        autoflush=False,
        expire_on_commit=False,
    )
    with restarted_sessions() as db:
        assistant = db.scalar(
            select(ChatMessage).where(ChatMessage.reply_to_message_id.is_not(None))
        )
        assert assistant is not None
        assert assistant.source_references == [source.model_dump(mode="json")]
        assert assistant.rag_performed is True
        assert assistant.knowledge_found is True
    restarted_engine.dispose()


def test_retrieval_failures_fail_the_chat_turn_without_a_fake_answer(api_context):
    client, factory = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    retrieval = FakeRetrievalService(error=KnowledgeVectorStoreError())
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    client.app.dependency_overrides[get_knowledge_retrieval_service] = lambda: retrieval

    response = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "What is this medicine used for?"},
    )

    assert response.status_code == 503
    assert fake_service.calls == []
    with factory() as db:
        messages = db.scalars(select(ChatMessage).order_by(ChatMessage.id)).all()
        assert [(message.role, message.processing_status) for message in messages] == [
            ("user", "failed")
        ]


def test_unrelated_sessions_do_not_receive_personal_records_or_rag_context(
    api_context,
):
    client, factory = api_context
    first_session = new_session(client)
    second_session = new_session(client)
    fake_service = FakeChatService()
    retrieval = FakeRetrievalService(
        KnowledgeRetrievalResult(performed=True, chunks=[])
    )
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    client.app.dependency_overrides[get_knowledge_retrieval_service] = lambda: retrieval
    with factory() as db:
        db.add(
            Medication(
                medicine_name="Private Recorded Medicine",
                status="active",
            )
        )
        db.commit()

    first = client.post(
        f"/api/v1/chat/sessions/{first_session}/messages",
        json={"content": "What is my medication record?"},
    )
    second = client.post(
        f"/api/v1/chat/sessions/{second_session}/messages",
        json={"content": "Hello"},
    )

    assert first.status_code == 200
    assert "Private Recorded Medicine" in fake_service.calls[0][1]
    assert second.status_code == 200
    assert fake_service.calls[1][2] == []
    assert "Private Recorded Medicine" not in repr(fake_service.calls[1])
    assert fake_service.calls[1][3] == ""
    assert second.json()["rag_performed"] is False


def test_messages_from_another_session_are_not_used_as_history(api_context):
    client, _ = api_context
    first_session = new_session(client)
    second_session = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service

    client.post(
        f"/api/v1/chat/sessions/{first_session}/messages",
        json={"content": "Private first-session message"},
    )
    second = client.post(
        f"/api/v1/chat/sessions/{second_session}/messages",
        json={"content": "Second session question"},
    )
    assert second.status_code == 200
    assert fake_service.calls[1][2] == []
    assert "Private first-session message" not in repr(fake_service.calls[1])


def test_failed_gemini_call_saves_no_fabricated_reply(api_context):
    client, factory = api_context
    session_id = new_session(client)
    client.app.dependency_overrides[get_gemini_service] = lambda: FakeChatService(
        error=GeminiRateLimitError("Gemini quota reached")
    )
    response = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "What should I know about my medication?"},
    )
    assert response.status_code == 429
    with factory() as db:
        messages = db.scalars(select(ChatMessage).order_by(ChatMessage.id)).all()
        assert [(item.role, item.processing_status) for item in messages] == [
            ("user", "failed")
        ]


def test_missing_api_key_and_message_length_validation(api_context):
    client, _ = api_context
    session_id = new_session(client)
    missing_key = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "What should I know about my medication?"},
    )
    assert missing_key.status_code == 503
    assert "GEMINI_API_KEY" in missing_key.json()["error"]["message"]
    assert "secret" not in missing_key.text.lower()

    too_long = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "x" * 4001},
    )
    assert too_long.status_code == 422
    assert client.get("/openapi.json").status_code == 200
    assert client.get("/docs").status_code == 200
    assert client.get("/api/v1/chat/sessions/999999").status_code == 404


def test_emergency_notice_does_not_call_gemini(api_context):
    client, _ = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    response = client.post(
        f"/api/v1/chat/sessions/{session_id}/messages",
        json={"content": "I am having trouble breathing"},
    )
    assert response.status_code == 200
    assert (
        "emergency medical care now" in response.json()["assistant_message"]["content"]
    )
    assert response.json()["safety_notice"]
    assert fake_service.calls == []


def test_chat_rate_limit_is_enforced(api_context):
    client, _ = api_context
    session_id = new_session(client)
    fake_service = FakeChatService()
    client.app.dependency_overrides[get_gemini_service] = lambda: fake_service
    client.app.state.chat_rate_limiter = ChatRateLimiter(1)
    path = f"/api/v1/chat/sessions/{session_id}/messages"
    assert client.post(path, json={"content": "First request"}).status_code == 200
    limited = client.post(path, json={"content": "Second request"})
    assert limited.status_code == 429
    assert limited.headers["Retry-After"] == "60"


def test_gemini_chat_calls_async_sdk_with_history_and_safety_instruction():
    settings = Settings(_env_file=None, gemini_api_key=SecretStr("test-key"))
    service = GeminiService(settings)
    calls = []

    class FakeModels:
        async def generate_content(self, **kwargs):
            calls.append(kwargs)
            return SimpleNamespace(text="Verified by the test boundary")

    service._async_client = SimpleNamespace(models=FakeModels())
    response = asyncio.run(
        service.generate_chat_response(
            "Current question",
            "Medication records: user-recorded test entry",
            [("user", "Earlier question"), ("assistant", "Earlier response")],
            knowledge_context="[1] Reference text: supported test text",
            knowledge_retrieval_performed=True,
        )
    )
    assert response == "Verified by the test boundary"
    assert len(calls) == 1
    assert calls[0]["model"] == settings.gemini_model
    assert "Never diagnose" in calls[0]["config"].system_instruction
    assert "drug-interaction" in calls[0]["config"].system_instruction
    assert [item.role for item in calls[0]["contents"]] == [
        "user",
        "model",
        "user",
    ]
    assert "Current question" in calls[0]["contents"][-1].parts[0].text
    assert "user-recorded test entry" in calls[0]["contents"][-1].parts[0].text
    assert (
        "[1] Reference text: supported test text"
        in calls[0]["contents"][-1].parts[0].text
    )


@pytest.mark.parametrize(
    ("status_code", "expected_error", "attempts"),
    [
        (403, GeminiAuthenticationError, 1),
        (429, GeminiRateLimitError, 1),
        (503, GeminiUnavailableError, 2),
    ],
)
def test_chat_provider_errors_are_mapped_without_disclosing_details(
    status_code, expected_error, attempts
):
    calls = []

    class FakeModels:
        async def generate_content(self, **_kwargs):
            calls.append(None)
            raise ClientError(
                status_code,
                {
                    "error": {
                        "message": "secret provider detail",
                        "status": "FAILED",
                    }
                },
            )

    service = GeminiService(
        Settings(_env_file=None, gemini_api_key=SecretStr("private-test-key"))
    )
    service._async_client = SimpleNamespace(models=FakeModels())
    with pytest.raises(expected_error) as error:
        asyncio.run(service.generate_chat_response("Question", "Context", []))
    assert len(calls) == attempts
    assert "secret provider detail" not in str(error.value)
    assert "private-test-key" not in str(error.value)


def test_chat_provider_timeout_and_empty_response_are_safe():
    calls = []

    class TimeoutModels:
        async def generate_content(self, **_kwargs):
            calls.append(None)
            await asyncio.sleep(0.1)

    service = GeminiService(
        Settings(
            _env_file=None,
            gemini_api_key=SecretStr("private-test-key"),
            gemini_request_timeout_seconds=0.05,
        )
    )
    service._async_client = SimpleNamespace(models=TimeoutModels())
    with pytest.raises(GeminiTimeoutError):
        asyncio.run(service.generate_chat_response("Question", "", []))
    assert len(calls) == 2

    class EmptyModels:
        async def generate_content(self, **_kwargs):
            return SimpleNamespace(text=" ")

    service._async_client = SimpleNamespace(models=EmptyModels())
    with pytest.raises(GeminiInvalidResponseError):
        asyncio.run(service.generate_chat_response("Question", "", []))

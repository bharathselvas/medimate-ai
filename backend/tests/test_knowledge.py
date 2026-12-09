import asyncio
from datetime import date
from io import BytesIO
from types import SimpleNamespace

import pytest
from google.genai import errors as genai_errors
from pypdf import PdfWriter
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.database.base import Base
from app.database.session import create_database_engine
from app.models import KnowledgeDocument
from app.services.errors import (
    GeminiRateLimitError,
    GeminiRequestError,
    GeminiUnavailableError,
    KnowledgeDocumentError,
)
from app.services.gemini import GeminiService
from app.services.knowledge import KnowledgeIngestionService
from app.services.knowledge_documents import (
    DocumentSection,
    chunk_document,
    extract_document,
    trusted_publisher_for_url,
)
from app.services.knowledge_vectors import KnowledgeVectorStore


def test_extract_text_document_and_reject_empty_or_unsupported():
    extracted = extract_document(
        b"# Verified title\n\nFirst paragraph.\n\n## Warnings\n\nSecond paragraph.",
        "text",
        title_override="Verified title",
    )

    assert extracted.title == "Verified title"
    assert [section.heading for section in extracted.sections] == [
        "Verified title",
        "Warnings",
    ]
    assert extracted.sections[1].text == "Second paragraph."

    with pytest.raises(KnowledgeDocumentError) as error:
        extract_document(b" \n ", "text", title_override="Empty")
    assert error.value.safe_code == "empty_document"
    with pytest.raises(KnowledgeDocumentError, match="Supported document types"):
        extract_document(b"content", "docx", title_override="Unsupported")


def test_scanned_pdf_is_not_silently_accepted():
    buffer = BytesIO()
    writer = PdfWriter()
    writer.add_blank_page(width=100, height=100)
    writer.write(buffer)
    with pytest.raises(KnowledgeDocumentError, match="scanned"):
        extract_document(buffer.getvalue(), "pdf", title_override="Scanned")


def test_chunking_preserves_provenance_and_overlaps():
    section = DocumentSection(
        heading="Warnings",
        text=" ".join(f"term{index}" for index in range(40)),
        page_number=3,
    )

    chunks = chunk_document(
        "Reference title",
        [section],
        max_characters=100,
        overlap_characters=20,
    )

    assert len(chunks) > 1
    assert all(
        chunk.text.startswith("Reference title\nWarnings\n\n")
        and chunk.section_heading == "Warnings"
        and chunk.page_number == 3
        for chunk in chunks
    )
    assert chunks[0].text.splitlines()[-1].split()[-1] in chunks[1].text
    assert [chunk.chunk_index for chunk in chunks] == list(range(len(chunks)))


def test_trusted_source_metadata_preserves_jurisdiction():
    _, source = trusted_publisher_for_url(
        "https://medlineplus.gov/druginfo/meds/a681004.html"
    )
    assert source.publisher == "MedlinePlus, U.S. National Library of Medicine"
    assert source.jurisdiction == "United States"

    with pytest.raises(KnowledgeDocumentError, match="secret query"):
        trusted_publisher_for_url(
            "https://medlineplus.gov/druginfo/meds/a681004.html?X-Api-Key=not-a-key"
        )
    with pytest.raises(KnowledgeDocumentError, match="allowlist"):
        trusted_publisher_for_url("https://example.com/medical")


def test_knowledge_api_rejects_paths_outside_incoming_directory(api_context):
    client, _ = api_context

    response = client.post(
        "/api/v1/knowledge/documents/ingest",
        json={
            "source_url": "https://medlineplus.gov/druginfo/meds/a681004.html",
            "relative_path": "../private.txt",
        },
    )

    assert response.status_code == 422
    assert response.json()["error"]["code"] == "invalid_local_path"


def test_chroma_persistence_query_and_deletion(tmp_path):
    store = KnowledgeVectorStore(tmp_path)
    store.upsert_chunks(
        ["stable-id"],
        ["Synthetic test chunk"],
        [[1.0, 0.0, 0.0]],
        [{"document_id": "doc-1", "chunk_index": 0}],
    )

    reopened = KnowledgeVectorStore(tmp_path)
    result = reopened.query([1.0, 0.0, 0.0])
    assert result[0]["id"] == "stable-id"
    assert result[0]["metadata"]["document_id"] == "doc-1"
    reopened.delete_ids(["stable-id"])
    assert reopened.count() == 0


def test_embeddings_are_batched_and_retry_transient_errors(monkeypatch):
    asyncio.run(_test_embeddings_are_batched_and_retry_transient_errors(monkeypatch))


async def _test_embeddings_are_batched_and_retry_transient_errors(monkeypatch):
    calls = []

    class FakeModels:
        async def embed_content(self, *, model, contents, config):
            calls.append((model, list(contents), config.task_type))
            if len(calls) == 1:
                raise genai_errors.ServerError(503, {"error": {"message": "retry"}})
            return SimpleNamespace(
                embeddings=[
                    SimpleNamespace(values=[float(len(text)), 1.0]) for text in contents
                ]
            )

    async def no_wait(_):
        return None

    monkeypatch.setattr("app.services.gemini.asyncio.sleep", no_wait)
    settings = Settings(
        _env_file=None,
        gemini_api_key="test-key",
        gemini_embedding_model="models/test-embedding",
    )
    service = GeminiService(settings)
    service._async_client = SimpleNamespace(models=FakeModels())

    vectors = await service.embed_texts(
        ["one", "two", "three"],
        task_type="RETRIEVAL_DOCUMENT",
        batch_size=2,
    )

    assert vectors == [[3.0, 1.0], [3.0, 1.0], [5.0, 1.0]]
    assert len(calls) == 3
    assert all(call[0] == "models/test-embedding" for call in calls)
    assert all(call[2] == "RETRIEVAL_DOCUMENT" for call in calls)


def test_embedding_rate_limit_has_bounded_retry(monkeypatch):
    asyncio.run(_test_embedding_rate_limit_has_bounded_retry(monkeypatch))


async def _test_embedding_rate_limit_has_bounded_retry(monkeypatch):
    attempts = 0

    class RateLimitedModels:
        async def embed_content(self, **_):
            nonlocal attempts
            attempts += 1
            raise genai_errors.ClientError(429, {"error": {"message": "quota"}})

    async def no_wait(_):
        return None

    monkeypatch.setattr("app.services.gemini.asyncio.sleep", no_wait)
    service = GeminiService(Settings(_env_file=None, gemini_api_key="test-key"))
    service._async_client = SimpleNamespace(models=RateLimitedModels())

    with pytest.raises(GeminiRateLimitError):
        await service.embed_texts(["synthetic input"], batch_size=1)
    assert attempts == 2


def test_permanent_embedding_error_is_not_retried(monkeypatch):
    asyncio.run(_test_permanent_embedding_error_is_not_retried(monkeypatch))


async def _test_permanent_embedding_error_is_not_retried(monkeypatch):
    attempts = 0

    class FailedModels:
        async def embed_content(self, **_):
            nonlocal attempts
            attempts += 1
            raise genai_errors.ClientError(404, {"error": {"message": "missing"}})

    service = GeminiService(Settings(_env_file=None, gemini_api_key="test-key"))
    service._async_client = SimpleNamespace(models=FailedModels())

    with pytest.raises(GeminiRequestError):
        await service.embed_texts(["synthetic input"], batch_size=1)
    assert attempts == 1


def test_ingestion_is_idempotent_and_replaces_changed_chunks(tmp_path):
    asyncio.run(_test_ingestion_is_idempotent_and_replaces_changed_chunks(tmp_path))


async def _test_ingestion_is_idempotent_and_replaces_changed_chunks(tmp_path):
    class FakeGemini:
        def __init__(self):
            self.calls = 0
            self.fail = False

        async def embed_texts(self, texts, **_):
            self.calls += 1
            if self.fail:
                raise GeminiUnavailableError("temporary embedding failure")
            return [[float(len(text)), 1.0] for text in texts]

    settings = Settings(
        _env_file=None,
        data_directory=tmp_path / "data",
        knowledge_chunk_size=300,
        knowledge_chunk_overlap=30,
        knowledge_embedding_batch_size=4,
        gemini_embedding_model="gemini-embedding-test",
    )
    engine = create_database_engine(f"sqlite:///{tmp_path / 'registry.db'}")
    Base.metadata.create_all(engine)
    session = Session(engine)
    gemini = FakeGemini()
    vectors = KnowledgeVectorStore(settings.data_directory)
    service = KnowledgeIngestionService(settings, gemini, vectors)
    source_url = "https://medlineplus.gov/druginfo/meds/a681004.html"
    document_path = tmp_path / "reference.txt"

    try:
        document_path.write_text(
            "# Acetaminophen reference\n\n" + " ".join(f"term{i}" for i in range(120)),
            encoding="utf-8",
        )
        first = await service.ingest_local_file(
            session,
            document_path,
            source_url=source_url,
            title="Acetaminophen: MedlinePlus Drug Information",
            publication_date=date(2025, 1, 1),
        )
        assert first.document.ingestion_status == "indexed"
        assert first.document.jurisdiction == "United States"
        assert first.document.chunk_count > 1
        row = session.scalar(select(KnowledgeDocument))
        assert row is not None
        old_ids = set(row.vector_chunk_ids)
        assert len(old_ids) == first.document.chunk_count
        detail = service.get_document(session, first.document.id)
        assert all(
            chunk.publisher == "MedlinePlus, U.S. National Library of Medicine"
            and chunk.jurisdiction == "United States"
            and chunk.source_url == source_url
            for chunk in detail.chunks
        )

        repeated = await service.ingest_local_file(
            session,
            document_path,
            source_url=source_url,
            title="Acetaminophen: MedlinePlus Drug Information",
            publication_date=date(2025, 1, 1),
        )
        assert repeated.already_indexed
        assert gemini.calls == 1

        document_path.write_text(
            "# Acetaminophen reference\n\nChanged content " * 80,
            encoding="utf-8",
        )
        gemini.fail = True
        with pytest.raises(GeminiUnavailableError):
            await service.ingest_local_file(
                session,
                document_path,
                source_url=source_url,
                title="Acetaminophen: MedlinePlus Drug Information",
                publication_date=date(2025, 1, 1),
            )
        row = session.scalar(select(KnowledgeDocument))
        assert row is not None
        assert row.content_hash == first.document.content_hash
        assert set(row.vector_chunk_ids) == old_ids
        assert vectors.count() == len(old_ids)

        gemini.fail = False
        changed = await service.ingest_local_file(
            session,
            document_path,
            source_url=source_url,
            title="Acetaminophen: MedlinePlus Drug Information",
            publication_date=date(2025, 1, 1),
        )
        row = session.scalar(select(KnowledgeDocument))
        assert not changed.already_indexed
        assert row is not None
        assert row.content_hash != first.document.content_hash
        assert row.chunk_count == changed.document.chunk_count
        assert vectors.count() == row.chunk_count
        assert old_ids.isdisjoint(set(row.vector_chunk_ids))

        vectors.delete_ids([row.vector_chunk_ids[0]])
        restarted_service = KnowledgeIngestionService(settings, gemini, vectors)
        indexed_documents = restarted_service.list_documents(session)
        assert indexed_documents[0].ingestion_status == "failed"
        assert indexed_documents[0].safe_error == "missing_vectors"
        assert indexed_documents[0].chunk_count == 0
        assert vectors.count() == 0

        service.delete_document(session, row.id)
        assert session.scalar(select(KnowledgeDocument)) is None
    finally:
        session.close()
        engine.dispose()

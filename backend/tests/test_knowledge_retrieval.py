import asyncio
from datetime import date
from types import SimpleNamespace

import pytest
from sqlalchemy.orm import Session

from app.config import Settings
from app.database.base import Base
from app.database.session import create_database_engine
from app.models import KnowledgeDocument
from app.services.errors import (
    GeminiUnavailableError,
    KnowledgeVectorStoreError,
)
from app.services.knowledge_retrieval import KnowledgeRetrievalService
from app.services.knowledge_vectors import KnowledgeVectorStore

_SOURCE_URL = "https://medlineplus.gov/druginfo/meds/a681004.html"


class FakeEmbeddings:
    def __init__(self):
        self.calls = []
        self.error = None

    async def embed_texts(self, texts, **kwargs):
        self.calls.append((texts, kwargs))
        if self.error is not None:
            raise self.error
        query = texts[0].casefold()
        return [[-1.0, 0.0] if "unrelated" in query else [1.0, 0.0]]


def _retrieval_fixture(tmp_path, *, min_similarity=0.35):
    settings = Settings(
        _env_file=None,
        data_directory=tmp_path / "data",
        knowledge_retrieval_top_k=5,
        knowledge_retrieval_min_similarity=min_similarity,
    )
    engine = create_database_engine(f"sqlite:///{tmp_path / 'registry.db'}")
    Base.metadata.create_all(engine)
    db = Session(engine)
    vector_store = KnowledgeVectorStore(settings.data_directory)
    embeddings = FakeEmbeddings()

    chunk_ids = ["chunk-1", "chunk-duplicate", "chunk-2", "chunk-low"]
    chunk_texts = [
        "Acetaminophen is used to relieve pain and reduce fever.",
        "Acetaminophen is used to relieve pain and reduce fever.",
        "Follow the directions on the product label.",
        "A synthetic unrelated reference sentence.",
    ]
    document = KnowledgeDocument(
        id="medical-doc-1",
        source_key="source-key-1",
        title="Acetaminophen: MedlinePlus Drug Information",
        publisher="MedlinePlus, U.S. National Library of Medicine",
        source_url=_SOURCE_URL,
        document_type="web_page",
        jurisdiction="United States",
        publication_date=date(2025, 1, 1),
        content_hash="content-hash-1",
        ingestion_status="indexed",
        chunk_count=len(chunk_ids),
        embedding_model="gemini-embedding-001",
        vector_chunk_ids=chunk_ids,
    )
    db.add(document)
    db.commit()
    vector_store.upsert_chunks(
        chunk_ids,
        chunk_texts,
        [
            [1.0, 0.0],
            [0.99, 0.1],
            [0.8, 0.6],
            [0.0, 1.0],
        ],
        [{"document_id": document.id} for _ in chunk_ids],
    )
    retrieval = KnowledgeRetrievalService(settings, embeddings, vector_store)
    return db, engine, embeddings, vector_store, retrieval


def test_relevant_retrieval_returns_verified_metadata_and_filters_repetition(
    tmp_path,
):
    db, engine, embeddings, _, retrieval = _retrieval_fixture(tmp_path)
    try:
        result = asyncio.run(retrieval.retrieve(db, "What is acetaminophen used for?"))

        assert result.performed
        assert len(result.sources) == 2
        assert result.sources[0].document_id == "medical-doc-1"
        assert result.sources[0].title == "Acetaminophen: MedlinePlus Drug Information"
        assert (
            result.sources[0].source_name
            == "MedlinePlus, U.S. National Library of Medicine"
        )
        assert result.sources[0].source_url == _SOURCE_URL
        assert result.sources[0].jurisdiction == "United States"
        assert result.sources[0].publication_date == date(2025, 1, 1)
        assert result.sources[0].chunk_id == "chunk-1"
        assert result.sources[0].similarity_score == pytest.approx(1.0)
        assert result.sources[0].cosine_distance == pytest.approx(0.0)
        assert result.sources[0].citation_id == "1"
        assert result.sources[1].citation_id == "2"
        assert result.chunks[0].text in result.prompt_context()
        assert embeddings.calls[0][1]["task_type"] == "RETRIEVAL_QUERY"
    finally:
        db.close()
        engine.dispose()


def test_unrelated_query_is_filtered_by_cosine_similarity_threshold(tmp_path):
    db, engine, _, _, retrieval = _retrieval_fixture(
        tmp_path,
        min_similarity=0.35,
    )
    try:
        result = asyncio.run(retrieval.retrieve(db, "An unrelated astronomy question"))
        assert result.performed
        assert result.sources == []
        assert result.prompt_context() == ""
    finally:
        db.close()
        engine.dispose()


def test_empty_collection_skips_embedding_and_returns_no_sources(tmp_path):
    settings = Settings(_env_file=None, data_directory=tmp_path / "data")
    engine = create_database_engine(f"sqlite:///{tmp_path / 'registry.db'}")
    Base.metadata.create_all(engine)
    db = Session(engine)
    embeddings = FakeEmbeddings()
    retrieval = KnowledgeRetrievalService(
        settings,
        embeddings,
        KnowledgeVectorStore(settings.data_directory),
    )
    try:
        result = asyncio.run(retrieval.retrieve(db, "What is this medicine used for?"))
        assert result.performed
        assert not result.chunks
        assert not embeddings.calls
    finally:
        db.close()
        engine.dispose()


def test_embedding_and_vector_store_failures_are_explicit(tmp_path, monkeypatch):
    db, engine, embeddings, vector_store, retrieval = _retrieval_fixture(tmp_path)
    try:
        embeddings.error = GeminiUnavailableError("embedding temporarily unavailable")
        with pytest.raises(GeminiUnavailableError):
            asyncio.run(retrieval.retrieve(db, "What is acetaminophen used for?"))

        embeddings.error = None

        def fail_count():
            raise KnowledgeVectorStoreError()

        monkeypatch.setattr(vector_store, "count", fail_count)
        with pytest.raises(KnowledgeVectorStoreError):
            asyncio.run(retrieval.retrieve(db, "What is acetaminophen used for?"))
    finally:
        db.close()
        engine.dispose()


def test_malformed_and_below_threshold_candidates_are_excluded(tmp_path):
    settings = Settings(
        _env_file=None,
        knowledge_retrieval_min_similarity=0.5,
    )
    retrieval = KnowledgeRetrievalService(
        settings,
        SimpleNamespace(),
        SimpleNamespace(),
    )

    results = retrieval._validated_candidates(
        [
            {
                "id": "good",
                "document": "Supported text",
                "metadata": {"document_id": "doc"},
                "distance": 0.2,
            },
            {
                "id": "below-threshold",
                "document": "Unrelated text",
                "metadata": {"document_id": "doc"},
                "distance": 0.8,
            },
            {
                "id": "bad-distance",
                "document": "Invalid score",
                "metadata": {"document_id": "doc"},
                "distance": float("nan"),
            },
            {
                "id": "empty",
                "document": " ",
                "metadata": {"document_id": "doc"},
                "distance": 0.1,
            },
            {
                "id": "heading-only",
                "document": "Acetaminophen\nWarnings",
                "metadata": {
                    "document_id": "doc",
                    "title": "Acetaminophen",
                    "section_heading": "Warnings",
                },
                "distance": 0.1,
            },
        ]
    )

    assert [result["chunk_id"] for result in results] == ["good"]

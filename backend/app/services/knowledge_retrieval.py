from __future__ import annotations

from dataclasses import dataclass
import math
import re
from typing import Any

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import Settings
from app.models import KnowledgeDocument
from app.schemas.chat import ChatSourceReference
from app.services.errors import GeminiInvalidResponseError, KnowledgeVectorStoreError
from app.services.gemini import GeminiService
from app.services.knowledge_vectors import KnowledgeVectorStore

_MEDICAL_QUERY_TERMS = re.compile(
    r"\b(medicines?|medications?|meds|drugs?|pills?|tablets?|capsules?|"
    r"doses?|dosage|prescriptions?|side effects?|symptoms?|diseases?|"
    r"conditions?|treatments?|medical|health|allerg(?:y|ies)|pain|fever|"
    r"adverse effects?|warnings?|contraindications?|take|taking)\b",
    re.IGNORECASE,
)
_MEDICAL_QUESTION_SHAPES = re.compile(
    r"\b(?:what|which|how|tell me|does|do|is|are|can)\b.{0,100}\b"
    r"(?:used for|uses of|work|works|symptoms?|treat|treats|treatment|"
    r"side effects?|warning|warnings|safe|effective|cause|causes|"
    r"relieve|relieves|reduce|reduces)\b",
    re.IGNORECASE,
)
_MAX_CHUNK_TEXT_CHARS = 10000
_MAX_CONTEXT_CHARS = 12000


def should_retrieve_medical_knowledge(message: str) -> bool:
    return bool(
        _MEDICAL_QUERY_TERMS.search(message) or _MEDICAL_QUESTION_SHAPES.search(message)
    )


@dataclass(frozen=True)
class RetrievedChunk:
    text: str
    source: ChatSourceReference


@dataclass(frozen=True)
class KnowledgeRetrievalResult:
    performed: bool
    chunks: list[RetrievedChunk]

    @property
    def sources(self) -> list[ChatSourceReference]:
        return [chunk.source for chunk in self.chunks]

    def prompt_context(self) -> str:
        return "\n\n".join(
            (
                f"[{chunk.source.citation_id}] Title: {chunk.source.title}\n"
                f"Publisher: {chunk.source.source_name}\n"
                f"Source URL (metadata only; cite by number): "
                f"{chunk.source.source_url}\n"
                f"Jurisdiction: {chunk.source.jurisdiction or 'not recorded'}\n"
                f"Publication/update date: "
                f"{chunk.source.publication_date.isoformat() if chunk.source.publication_date else 'not recorded'}\n"
                f"Reference text:\n{chunk.text}"
            )
            for chunk in self.chunks
        )


class KnowledgeRetrievalService:
    def __init__(
        self,
        app_settings: Settings,
        gemini_service: GeminiService,
        vector_store: KnowledgeVectorStore,
    ) -> None:
        self._settings = app_settings
        self._gemini = gemini_service
        self._vectors = vector_store

    async def retrieve(self, db: Session, query: str) -> KnowledgeRetrievalResult:
        if self._vectors.distance_metric != "cosine":
            raise KnowledgeVectorStoreError(
                "The medical knowledge collection does not use cosine distance"
            )
        if self._vectors.count() == 0:
            return KnowledgeRetrievalResult(performed=True, chunks=[])

        embeddings = await self._gemini.embed_texts(
            [query],
            task_type="RETRIEVAL_QUERY",
            batch_size=1,
        )
        if len(embeddings) != 1 or not embeddings[0]:
            raise GeminiInvalidResponseError(
                "Gemini returned no embedding for the medical knowledge query"
            )

        candidates = self._vectors.query(
            embeddings[0],
            limit=self._settings.knowledge_retrieval_top_k,
        )
        valid = self._validated_candidates(candidates)
        if not valid:
            return KnowledgeRetrievalResult(performed=True, chunks=[])

        document_ids = {item["document_id"] for item in valid}
        documents = db.scalars(
            select(KnowledgeDocument).where(
                KnowledgeDocument.id.in_(document_ids),
                KnowledgeDocument.ingestion_status == "indexed",
            )
        ).all()
        document_by_id = {document.id: document for document in documents}

        chunks: list[RetrievedChunk] = []
        seen_ids: set[str] = set()
        seen_text: set[str] = set()
        chunks_per_document: dict[str, int] = {}
        max_per_document = min(3, self._settings.knowledge_retrieval_top_k)
        for item in valid:
            chunk_id = item["chunk_id"]
            document_id = item["document_id"]
            document = document_by_id.get(document_id)
            if (
                document is None
                or chunk_id not in (document.vector_chunk_ids or [])
                or chunk_id in seen_ids
                or chunks_per_document.get(document_id, 0) >= max_per_document
            ):
                continue
            normalized_text = " ".join(item["text"].casefold().split())
            if normalized_text in seen_text:
                continue
            if not document.title.strip() or not document.publisher.strip():
                continue
            if not document.source_url.strip():
                continue

            citation_id = str(len(chunks) + 1)
            reference = ChatSourceReference(
                citation_id=citation_id,
                document_id=document.id,
                title=document.title,
                source_name=document.publisher,
                source_url=document.source_url,
                jurisdiction=document.jurisdiction or None,
                publication_date=document.publication_date,
                chunk_id=chunk_id,
                similarity_score=item["similarity"],
                cosine_distance=item["distance"],
            )
            retrieved_chunk = RetrievedChunk(text=item["text"], source=reference)
            proposed = KnowledgeRetrievalResult(
                performed=True,
                chunks=[*chunks, retrieved_chunk],
            )
            if len(proposed.prompt_context()) > _MAX_CONTEXT_CHARS:
                continue
            chunks.append(retrieved_chunk)
            seen_ids.add(chunk_id)
            seen_text.add(normalized_text)
            chunks_per_document[document_id] = (
                chunks_per_document.get(document_id, 0) + 1
            )

        return KnowledgeRetrievalResult(performed=True, chunks=chunks)

    def _validated_candidates(
        self, candidates: list[dict[str, Any]]
    ) -> list[dict[str, Any]]:
        valid: list[dict[str, Any]] = []
        for candidate in candidates:
            try:
                chunk_id = candidate["id"]
                text = candidate["document"]
                metadata = candidate["metadata"]
                document_id = metadata["document_id"]
                distance = float(candidate["distance"])
            except (KeyError, TypeError, ValueError):
                continue
            if (
                not isinstance(chunk_id, str)
                or not chunk_id
                or not isinstance(document_id, str)
                or not document_id
                or not isinstance(text, str)
                or not text.strip()
                or len(text) > _MAX_CHUNK_TEXT_CHARS
                or not math.isfinite(distance)
                or not 0 <= distance <= 2
            ):
                continue
            heading_values = {
                " ".join(str(metadata.get(key, "")).casefold().split())
                for key in ("title", "section_heading")
                if metadata.get(key)
            }
            body_lines = [
                line.strip()
                for line in text.splitlines()
                if line.strip()
                and " ".join(line.casefold().split()) not in heading_values
            ]
            if not body_lines:
                continue
            similarity = 1 - distance
            if similarity < self._settings.knowledge_retrieval_min_similarity:
                continue
            valid.append(
                {
                    "chunk_id": chunk_id,
                    "document_id": document_id,
                    "text": text.strip(),
                    "distance": distance,
                    "similarity": similarity,
                }
            )
        return valid

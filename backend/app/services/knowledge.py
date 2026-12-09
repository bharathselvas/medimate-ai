from __future__ import annotations

import asyncio
from copy import deepcopy
from datetime import date, timedelta
from hashlib import sha256
import logging
import os
from pathlib import Path
import threading
from typing import Any
from uuid import uuid4

import httpx
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.config import Settings
from app.database.types import utc_now
from app.models import KnowledgeDocument
from app.schemas.knowledge import (
    KnowledgeChunkMetadata,
    KnowledgeDocumentDetail,
    KnowledgeDocumentResponse,
    KnowledgeIngestResponse,
)
from app.services.errors import (
    ConflictError,
    GeminiError,
    KnowledgeDocumentError,
    KnowledgeVectorStoreError,
    NotFoundError,
)
from app.services.gemini import GeminiService
from app.services.knowledge_documents import (
    ExtractedDocument,
    chunk_document,
    extract_document,
    trusted_publisher_for_url,
)
from app.services.knowledge_vectors import KnowledgeVectorStore

logger = logging.getLogger(__name__)
_HTTP_USER_AGENT = "MediMateAI-KnowledgeImporter/1.0"
_URL_TIMEOUT_SECONDS = 30
_INGESTION_STALE_AFTER = timedelta(minutes=30)


def _digest(value: bytes | str) -> str:
    data = value.encode("utf-8") if isinstance(value, str) else value
    return sha256(data).hexdigest()


def _document_response(document: KnowledgeDocument) -> KnowledgeDocumentResponse:
    return KnowledgeDocumentResponse(
        id=document.id,
        title=document.title,
        publisher=document.publisher,
        source_url=document.source_url,
        document_type=document.document_type,
        jurisdiction=document.jurisdiction,
        publication_date=document.publication_date,
        retrieved_at=document.retrieved_at,
        content_hash=document.content_hash,
        ingestion_status=document.ingestion_status,
        chunk_count=document.chunk_count,
        embedding_model=document.embedding_model,
        safe_error=document.safe_error,
        created_at=document.created_at,
        updated_at=document.updated_at,
    )


class KnowledgeIngestionService:
    def __init__(
        self,
        app_settings: Settings,
        gemini_service: GeminiService,
        vector_store: KnowledgeVectorStore,
    ) -> None:
        self._settings = app_settings
        self._gemini = gemini_service
        self._vectors = vector_store
        self._reconciled = False
        self._reconcile_lock = threading.Lock()
        self._source_locks: dict[str, asyncio.Lock] = {}
        self._source_locks_guard = threading.Lock()

    def list_documents(self, db: Session) -> list[KnowledgeDocumentResponse]:
        self._ensure_reconciled(db)
        documents = db.scalars(
            select(KnowledgeDocument).order_by(
                KnowledgeDocument.updated_at.desc(),
                KnowledgeDocument.id.desc(),
            )
        ).all()
        return [_document_response(document) for document in documents]

    def get_document(self, db: Session, document_id: str) -> KnowledgeDocumentDetail:
        self._ensure_reconciled(db)
        document = self._get_document(db, document_id)
        chunks = self._vectors.get_chunks(document.vector_chunk_ids)
        if len(chunks) != document.chunk_count:
            raise KnowledgeVectorStoreError(
                "Knowledge document metadata and local vector chunks are inconsistent"
            )
        ordered_chunks = sorted(
            chunks.items(),
            key=lambda item: int(item[1]["metadata"].get("chunk_index", 0)),
        )
        metadata = [
            KnowledgeChunkMetadata(
                id=chunk_id,
                document_id=document.id,
                title=chunk["metadata"]["title"],
                publisher=chunk["metadata"]["publisher"],
                source_url=chunk["metadata"]["source_url"],
                jurisdiction=chunk["metadata"]["jurisdiction"],
                document_type=chunk["metadata"]["document_type"],
                content_hash=chunk["metadata"]["content_hash"],
                embedding_model=chunk["metadata"]["embedding_model"],
                section_heading=chunk["metadata"].get("section_heading") or None,
                page_number=(
                    int(chunk["metadata"]["page_number"])
                    if int(chunk["metadata"].get("page_number", -1)) > 0
                    else None
                ),
                chunk_index=int(chunk["metadata"]["chunk_index"]),
                character_count=int(chunk["metadata"]["character_count"]),
            )
            for chunk_id, chunk in ordered_chunks
        ]
        return KnowledgeDocumentDetail(
            **_document_response(document).model_dump(),
            chunks=metadata,
        )

    async def ingest_url(self, db: Session, source_url: str) -> KnowledgeIngestResponse:
        canonical_url, publisher_info = trusted_publisher_for_url(source_url)
        content, document_type = await self._fetch_url(canonical_url)
        extracted = extract_document(content, document_type)
        return await self._ingest(
            db,
            canonical_url,
            content,
            extracted,
            publisher_info.publisher,
            publisher_info.jurisdiction,
            publication_date=extracted.publication_date,
        )

    async def ingest_local_file(
        self,
        db: Session,
        path: Path,
        *,
        source_url: str,
        title: str | None = None,
        publication_date: date | None = None,
    ) -> KnowledgeIngestResponse:
        canonical_url, publisher_info = trusted_publisher_for_url(source_url)
        local_path = path.expanduser().resolve()
        try:
            if not local_path.is_file():
                raise KnowledgeDocumentError(
                    "Local document does not exist", "document_not_found"
                )
            size = local_path.stat().st_size
            if size > self._settings.knowledge_max_document_bytes:
                raise KnowledgeDocumentError(
                    "Document exceeds the configured size limit",
                    "document_too_large",
                )
            content = local_path.read_bytes()
        except KnowledgeDocumentError:
            raise
        except OSError:
            raise KnowledgeDocumentError(
                "Local document could not be read", "document_read_failed"
            ) from None

        suffix = local_path.suffix.casefold()
        document_type = {
            ".pdf": "pdf",
            ".txt": "text",
            ".md": "text",
        }.get(suffix)
        if document_type is None:
            raise KnowledgeDocumentError(
                "Only local PDF, TXT, and Markdown files are supported",
                "unsupported_document",
            )
        extracted = extract_document(
            content,
            document_type,
            title_override=title,
        )
        return await self._ingest(
            db,
            canonical_url,
            content,
            extracted,
            publisher_info.publisher,
            publisher_info.jurisdiction,
            publication_date=publication_date or extracted.publication_date,
        )

    async def _fetch_url(self, source_url: str) -> tuple[bytes, str]:
        try:
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(_URL_TIMEOUT_SECONDS),
                follow_redirects=False,
                headers={"User-Agent": _HTTP_USER_AGENT},
            ) as client:
                async with client.stream("GET", source_url) as response:
                    if response.status_code != 200:
                        raise KnowledgeDocumentError(
                            "Trusted source could not be retrieved successfully",
                            "source_fetch_failed",
                        )
                    content_type = (
                        response.headers.get("content-type", "")
                        .split(";", 1)[0]
                        .strip()
                        .casefold()
                    )
                    document_type = {
                        "text/html": "web_page",
                        "application/xhtml+xml": "web_page",
                        "application/pdf": "pdf",
                        "text/plain": "text",
                    }.get(content_type)
                    if document_type is None:
                        raise KnowledgeDocumentError(
                            "Trusted source returned an unsupported content type",
                            "unsupported_document",
                        )
                    chunks: list[bytes] = []
                    total = 0
                    async for block in response.aiter_bytes():
                        total += len(block)
                        if total > self._settings.knowledge_max_document_bytes:
                            raise KnowledgeDocumentError(
                                "Trusted source exceeds the configured size limit",
                                "document_too_large",
                            )
                        chunks.append(block)
                    content = b"".join(chunks)
        except KnowledgeDocumentError:
            raise
        except (httpx.TimeoutException, TimeoutError):
            raise KnowledgeDocumentError(
                "Trusted source retrieval timed out", "source_timeout"
            ) from None
        except httpx.HTTPError:
            raise KnowledgeDocumentError(
                "Trusted source could not be retrieved", "source_fetch_failed"
            ) from None
        if not content:
            raise KnowledgeDocumentError(
                "Trusted source returned an empty document", "empty_document"
            )
        return content, document_type

    async def _ingest(
        self,
        db: Session,
        source_url: str,
        content: bytes,
        extracted: ExtractedDocument,
        publisher: str,
        jurisdiction: str,
        *,
        publication_date: date | None,
    ) -> KnowledgeIngestResponse:
        source_key = _digest(source_url)
        with self._source_locks_guard:
            source_lock = self._source_locks.setdefault(source_key, asyncio.Lock())
        async with source_lock:
            return await self._ingest_serialized(
                db,
                source_url,
                content,
                extracted,
                publisher,
                jurisdiction,
                publication_date=publication_date,
            )

    async def _ingest_serialized(
        self,
        db: Session,
        source_url: str,
        content: bytes,
        extracted: ExtractedDocument,
        publisher: str,
        jurisdiction: str,
        *,
        publication_date: date | None,
    ) -> KnowledgeIngestResponse:
        self._ensure_reconciled(db)
        content_hash = _digest(content)
        source_key = _digest(source_url)
        embedding_model = self._settings.gemini_embedding_model
        try:
            chunks = chunk_document(
                extracted.title or "",
                extracted.sections,
                max_characters=self._settings.knowledge_chunk_size,
                overlap_characters=self._settings.knowledge_chunk_overlap,
            )
        except ValueError as exc:
            raise KnowledgeDocumentError(
                str(exc), "invalid_chunk_configuration"
            ) from None
        if not chunks:
            raise KnowledgeDocumentError(
                "Document contains no chunkable text", "empty_document"
            )

        document = db.scalar(
            select(KnowledgeDocument).where(KnowledgeDocument.source_key == source_key)
        )
        if document and document.ingestion_status == "ingesting":
            raise ConflictError("This knowledge document is already being ingested")
        if (
            document
            and document.ingestion_status == "indexed"
            and document.content_hash == content_hash
            and document.embedding_model == embedding_model
            and document.title == extracted.title
            and document.publication_date == publication_date
        ):
            document.retrieved_at = utc_now()
            document.updated_at = utc_now()
            db.commit()
            return KnowledgeIngestResponse(
                document=_document_response(document),
                already_indexed=True,
                chunks_embedded=0,
                embeddings_reused=document.chunk_count,
            )

        old_snapshot = self._snapshot(document) if document else None
        if document is None:
            document = KnowledgeDocument(
                id=str(uuid4()),
                source_key=source_key,
                title=extracted.title or "",
                publisher=publisher,
                source_url=source_url,
                document_type=extracted.document_type,
                jurisdiction=jurisdiction,
                publication_date=publication_date,
                retrieved_at=utc_now(),
                ingestion_status="ingesting",
            )
            db.add(document)
        try:
            if old_snapshot is not None:
                claimed = db.execute(
                    update(KnowledgeDocument)
                    .where(
                        KnowledgeDocument.id == document.id,
                        KnowledgeDocument.ingestion_status != "ingesting",
                    )
                    .values(
                        ingestion_status="ingesting",
                        safe_error=None,
                        updated_at=utc_now(),
                    )
                )
                if claimed.rowcount != 1:
                    db.rollback()
                    raise ConflictError(
                        "This knowledge document is already being ingested"
                    )
            db.commit()
            db.refresh(document)
        except ConflictError:
            db.rollback()
            raise
        except IntegrityError:
            db.rollback()
            raise ConflictError(
                "A document from this source is already being ingested"
            ) from None
        except Exception:
            db.rollback()
            raise

        old_ids = list(document.vector_chunk_ids or [])
        old_vectors: dict[str, dict[str, Any]] = {}
        new_ids: list[str] = []
        vector_write_started = False
        try:
            old_vectors = self._vectors.get_vectors(old_ids)
            if len(old_vectors) != len(old_ids):
                raise KnowledgeVectorStoreError(
                    "Existing knowledge vectors are inconsistent"
                )

            chunk_ids = [
                _digest(f"{document.id}\0{chunk.chunk_index}\0{chunk.text}")
                for chunk in chunks
            ]
            cache_keys = [
                _digest(f"{embedding_model}\0{chunk.text}") for chunk in chunks
            ]
            cached = self._vectors.get_cached_embeddings(cache_keys)
            missing_indices = [
                index for index, key in enumerate(cache_keys) if key not in cached
            ]
            fresh_embeddings: list[list[float]] = []
            if missing_indices:
                fresh_embeddings = await self._gemini.embed_texts(
                    [chunks[index].text for index in missing_indices],
                    task_type="RETRIEVAL_DOCUMENT",
                    batch_size=self._settings.knowledge_embedding_batch_size,
                )

            embeddings_by_index = {
                index: cached[key]
                for index, key in enumerate(cache_keys)
                if key in cached
            }
            embeddings_by_index.update(zip(missing_indices, fresh_embeddings))
            if len(embeddings_by_index) != len(chunks):
                raise KnowledgeVectorStoreError(
                    "Embedding cache returned an incomplete result"
                )
            embeddings = [embeddings_by_index[index] for index in range(len(chunks))]
            dimensions = {len(vector) for vector in embeddings}
            if len(dimensions) != 1 or not next(iter(dimensions), 0):
                raise KnowledgeVectorStoreError(
                    "Embedding vectors have inconsistent dimensions"
                )

            retrieved_at = utc_now().isoformat()
            metadatas = [
                {
                    "document_id": document.id,
                    "title": extracted.title or "",
                    "publisher": publisher,
                    "source_url": source_url,
                    "jurisdiction": jurisdiction,
                    "document_type": extracted.document_type,
                    "content_hash": content_hash,
                    "embedding_model": embedding_model,
                    "embedding_cache_key": cache_keys[index],
                    "section_heading": chunk.section_heading or "",
                    "page_number": chunk.page_number or -1,
                    "chunk_index": chunk.chunk_index,
                    "character_count": len(chunk.text),
                    "retrieved_at": retrieved_at,
                }
                for index, chunk in enumerate(chunks)
            ]
            new_ids = chunk_ids
            vector_write_started = True
            self._vectors.upsert_chunks(
                chunk_ids,
                [chunk.text for chunk in chunks],
                embeddings,
                metadatas,
            )

            document.title = extracted.title or ""
            document.publisher = publisher
            document.source_url = source_url
            document.document_type = extracted.document_type
            document.jurisdiction = jurisdiction
            document.publication_date = publication_date
            document.retrieved_at = utc_now()
            document.content_hash = content_hash
            document.ingestion_status = "indexed"
            document.chunk_count = len(chunks)
            document.embedding_model = embedding_model
            document.vector_chunk_ids = chunk_ids
            document.safe_error = None
            document.updated_at = utc_now()
            db.commit()
        except Exception as exc:
            db.rollback()
            restore_succeeded = True
            if vector_write_started:
                restore_succeeded = self._restore_vectors(old_vectors, old_ids, new_ids)
            self._restore_document_state(
                db,
                document.id,
                old_snapshot,
                (
                    _safe_error_code(exc)
                    if restore_succeeded
                    else "vector_rollback_failed"
                ),
                mark_failed=not restore_succeeded,
            )
            if isinstance(
                exc,
                (
                    KnowledgeDocumentError,
                    GeminiError,
                    KnowledgeVectorStoreError,
                    ConflictError,
                ),
            ):
                raise
            logger.warning(
                "Knowledge document ingestion failed (%s)",
                _safe_error_code(exc),
            )
            raise KnowledgeDocumentError(
                "Knowledge document ingestion failed", _safe_error_code(exc)
            ) from None

        stale_ids = [chunk_id for chunk_id in old_ids if chunk_id not in set(new_ids)]
        if stale_ids:
            try:
                self._vectors.delete_ids(stale_ids)
            except KnowledgeVectorStoreError:
                document.safe_error = "stale_vector_cleanup_pending"
                db.commit()
            else:
                document.safe_error = None
                db.commit()

        return KnowledgeIngestResponse(
            document=_document_response(document),
            already_indexed=False,
            chunks_embedded=len(missing_indices),
            embeddings_reused=len(chunks) - len(missing_indices),
        )

    @staticmethod
    def _snapshot(document: KnowledgeDocument) -> dict[str, Any]:
        return {
            "title": document.title,
            "publisher": document.publisher,
            "source_url": document.source_url,
            "document_type": document.document_type,
            "jurisdiction": document.jurisdiction,
            "publication_date": document.publication_date,
            "retrieved_at": document.retrieved_at,
            "content_hash": document.content_hash,
            "ingestion_status": document.ingestion_status,
            "chunk_count": document.chunk_count,
            "embedding_model": document.embedding_model,
            "vector_chunk_ids": list(document.vector_chunk_ids or []),
            "safe_error": document.safe_error,
        }

    def _restore_vectors(
        self,
        old_vectors: dict[str, dict[str, Any]],
        old_ids: list[str],
        new_ids: list[str],
    ) -> bool:
        try:
            if old_vectors:
                self._vectors.upsert_chunks(
                    list(old_vectors),
                    [item["document"] for item in old_vectors.values()],
                    [item["embedding"] for item in old_vectors.values()],
                    [item["metadata"] for item in old_vectors.values()],
                )
            self._vectors.delete_ids(
                [chunk_id for chunk_id in new_ids if chunk_id not in set(old_ids)]
            )
            return True
        except KnowledgeVectorStoreError:
            logger.error("Knowledge vector-store compensation failed")
            return False

    @staticmethod
    def _restore_document_state(
        db: Session,
        document_id: str,
        snapshot: dict[str, Any] | None,
        safe_error: str,
        *,
        mark_failed: bool,
    ) -> None:
        document = db.get(KnowledgeDocument, document_id)
        if document is None:
            return
        if snapshot is None or mark_failed:
            document.ingestion_status = "failed"
            document.chunk_count = 0
            document.embedding_model = None
            document.vector_chunk_ids = []
            document.safe_error = safe_error
        else:
            for field, value in snapshot.items():
                setattr(document, field, deepcopy(value))
            document.safe_error = safe_error
        document.updated_at = utc_now()
        db.commit()

    def _ensure_reconciled(self, db: Session) -> None:
        if self._reconciled:
            return
        with self._reconcile_lock:
            if self._reconciled:
                return
            documents = db.scalars(select(KnowledgeDocument)).all()
            stale_before = utc_now() - _INGESTION_STALE_AFTER
            active_ingestion = False
            for document in documents:
                if document.ingestion_status == "ingesting":
                    if document.updated_at > stale_before:
                        active_ingestion = True
                        continue
                    if (
                        document.content_hash
                        and document.vector_chunk_ids
                        and len(self._vectors.get_chunks(document.vector_chunk_ids))
                        == len(document.vector_chunk_ids)
                    ):
                        document.ingestion_status = "indexed"
                    else:
                        document.ingestion_status = "failed"
                    document.safe_error = "interrupted_ingestion"
                    document.updated_at = utc_now()
            db.commit()

            vector_records = self._vectors.list_chunk_ids()
            vector_owners = dict(vector_records)
            vector_ids = set(vector_owners)
            for document in documents:
                if document.ingestion_status != "indexed":
                    continue
                chunk_ids = list(document.vector_chunk_ids or [])
                if len(chunk_ids) != document.chunk_count or any(
                    chunk_id not in vector_ids or vector_owners[chunk_id] != document.id
                    for chunk_id in chunk_ids
                ):
                    document.ingestion_status = "failed"
                    document.chunk_count = 0
                    document.embedding_model = None
                    document.vector_chunk_ids = []
                    document.safe_error = "missing_vectors"
                    document.updated_at = utc_now()
            db.commit()

            active_ids = {
                chunk_id
                for document in documents
                if document.ingestion_status in {"indexed", "ingesting"}
                for chunk_id in (document.vector_chunk_ids or [])
            }
            orphan_ids = [
                chunk_id for chunk_id in vector_ids if chunk_id not in active_ids
            ]
            if orphan_ids and not active_ingestion:
                self._vectors.delete_ids(orphan_ids)
            for document in documents:
                if (
                    document.ingestion_status == "indexed"
                    and document.safe_error == "stale_vector_cleanup_pending"
                ):
                    document.safe_error = None
            db.commit()
            self._reconciled = not active_ingestion

    @staticmethod
    def _get_document(db: Session, document_id: str) -> KnowledgeDocument:
        document = db.get(KnowledgeDocument, document_id)
        if document is None:
            raise NotFoundError("Knowledge document not found")
        return document

    def delete_document(self, db: Session, document_id: str) -> None:
        self._ensure_reconciled(db)
        document = self._get_document(db, document_id)
        if document.ingestion_status == "ingesting":
            raise ConflictError("Knowledge document is being ingested")
        ids = list(document.vector_chunk_ids or [])
        previous_vectors = self._vectors.get_vectors(ids)
        if len(previous_vectors) != len(ids):
            raise KnowledgeVectorStoreError(
                "Knowledge document metadata and local vector chunks are inconsistent"
            )
        self._vectors.delete_ids(ids)
        try:
            db.delete(document)
            db.commit()
        except Exception:
            db.rollback()
            restored = self._restore_vectors(
                previous_vectors,
                ids,
                [],
            )
            if not restored:
                document = db.get(KnowledgeDocument, document_id)
                if document is not None:
                    document.ingestion_status = "failed"
                    document.chunk_count = 0
                    document.embedding_model = None
                    document.vector_chunk_ids = []
                    document.safe_error = "vector_rollback_failed"
                    db.commit()
            raise


def resolve_api_ingest_path(relative_path: str, data_directory: Path) -> Path:
    if "\\" in relative_path:
        raise KnowledgeDocumentError(
            "Use a relative path under the knowledge incoming directory",
            "invalid_local_path",
        )
    relative = Path(relative_path)
    if relative.is_absolute() or any(
        part in {"", ".", ".."} for part in relative.parts
    ):
        raise KnowledgeDocumentError(
            "Use a relative path under the knowledge incoming directory",
            "invalid_local_path",
        )
    root = (data_directory.expanduser() / "knowledge" / "incoming").resolve()
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(root, 0o700)
    path = (root / relative).resolve()
    if not path.is_relative_to(root) or not path.is_file():
        raise KnowledgeDocumentError(
            "Local document must be inside the knowledge incoming directory",
            "invalid_local_path",
        )
    return path


def _safe_error_code(error: Exception) -> str:
    if isinstance(error, KnowledgeDocumentError):
        return error.safe_code
    if isinstance(error, KnowledgeVectorStoreError):
        return "vector_store_failed"
    if isinstance(error, GeminiError):
        return error.error_code
    return "ingestion_failed"

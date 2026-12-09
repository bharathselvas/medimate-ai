from __future__ import annotations

from pathlib import Path
import os
from typing import Any

import chromadb
from chromadb.config import Settings as ChromaSettings

from app.services.errors import KnowledgeVectorStoreError

_COLLECTION_NAME = "medimate_medical_knowledge"
_MAX_VECTOR_BATCH = 128


class KnowledgeVectorStore:
    def __init__(self, data_directory: Path) -> None:
        root = (data_directory.expanduser() / "knowledge" / "chroma").resolve()
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(root, 0o700)
        try:
            self._client = chromadb.PersistentClient(
                path=str(root),
                settings=ChromaSettings(
                    anonymized_telemetry=False,
                    allow_reset=False,
                ),
            )
            self._collection = self._client.get_or_create_collection(
                name=_COLLECTION_NAME,
                metadata={"hnsw:space": "cosine"},
                embedding_function=None,
            )
        except Exception:
            raise KnowledgeVectorStoreError() from None

    @property
    def collection_name(self) -> str:
        return _COLLECTION_NAME

    @property
    def distance_metric(self) -> str | None:
        metadata = self._collection.metadata or {}
        metric = metadata.get("hnsw:space")
        return str(metric) if metric is not None else None

    def count(self) -> int:
        try:
            return self._collection.count()
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def get_cached_embeddings(self, cache_keys: list[str]) -> dict[str, list[float]]:
        if not cache_keys:
            return {}
        try:
            cached: dict[str, list[float]] = {}
            for offset in range(0, len(cache_keys), _MAX_VECTOR_BATCH):
                result = self._collection.get(
                    where={
                        "embedding_cache_key": {
                            "$in": cache_keys[offset : offset + _MAX_VECTOR_BATCH]
                        }
                    },
                    include=["metadatas", "embeddings"],
                )
                embeddings = result.get("embeddings")
                if embeddings is None:
                    continue
                vectors = (
                    embeddings.tolist() if hasattr(embeddings, "tolist") else embeddings
                )
                for metadata, vector in zip(result.get("metadatas") or [], vectors):
                    if metadata and metadata.get("embedding_cache_key") and vector:
                        cached[str(metadata["embedding_cache_key"])] = [
                            float(value) for value in vector
                        ]
            return cached
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def upsert_chunks(
        self,
        ids: list[str],
        texts: list[str],
        embeddings: list[list[float]],
        metadatas: list[dict[str, Any]],
    ) -> None:
        if not (len(ids) == len(texts) == len(embeddings) == len(metadatas)):
            raise ValueError("Vector chunk fields must have matching lengths")
        if not ids:
            return
        try:
            max_batch = min(
                _MAX_VECTOR_BATCH,
                max(1, int(self._client.get_max_batch_size())),
            )
            for offset in range(0, len(ids), max_batch):
                end = offset + max_batch
                self._collection.upsert(
                    ids=ids[offset:end],
                    documents=texts[offset:end],
                    embeddings=embeddings[offset:end],
                    metadatas=metadatas[offset:end],
                )
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def get_chunks(self, ids: list[str]) -> dict[str, dict[str, Any]]:
        if not ids:
            return {}
        try:
            result = self._collection.get(
                ids=ids,
                include=["metadatas", "documents"],
            )
            return {
                chunk_id: {
                    "metadata": metadata or {},
                    "document": document or "",
                }
                for chunk_id, metadata, document in zip(
                    result.get("ids") or [],
                    result.get("metadatas") or [],
                    result.get("documents") or [],
                )
            }
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def get_vectors(self, ids: list[str]) -> dict[str, dict[str, Any]]:
        if not ids:
            return {}
        try:
            result = self._collection.get(
                ids=ids,
                include=["metadatas", "documents", "embeddings"],
            )
            embedding_values = result.get("embeddings")
            vectors = (
                embedding_values.tolist()
                if hasattr(embedding_values, "tolist")
                else embedding_values or []
            )
            return {
                chunk_id: {
                    "metadata": metadata or {},
                    "document": document or "",
                    "embedding": [float(value) for value in vector],
                }
                for chunk_id, metadata, document, vector in zip(
                    result.get("ids") or [],
                    result.get("metadatas") or [],
                    result.get("documents") or [],
                    vectors,
                )
            }
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def delete_ids(self, ids: list[str]) -> None:
        if not ids:
            return
        try:
            max_batch = min(
                _MAX_VECTOR_BATCH,
                max(1, int(self._client.get_max_batch_size())),
            )
            for offset in range(0, len(ids), max_batch):
                self._collection.delete(ids=ids[offset : offset + max_batch])
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def list_chunk_ids(self) -> list[tuple[str, str | None]]:
        try:
            result = self._collection.get(include=["metadatas"])
            return [
                (chunk_id, (metadata or {}).get("document_id"))
                for chunk_id, metadata in zip(
                    result.get("ids") or [], result.get("metadatas") or []
                )
            ]
        except Exception:
            raise KnowledgeVectorStoreError() from None

    def query(self, embedding: list[float], *, limit: int = 5) -> list[dict[str, Any]]:
        try:
            result = self._collection.query(
                query_embeddings=[embedding],
                n_results=min(limit, self._collection.count()),
                include=["documents", "metadatas", "distances"],
            )
            ids = (result.get("ids") or [[]])[0]
            documents = (result.get("documents") or [[]])[0]
            metadatas = (result.get("metadatas") or [[]])[0]
            distances = (result.get("distances") or [[]])[0]
            return [
                {
                    "id": chunk_id,
                    "document": document,
                    "metadata": metadata or {},
                    "distance": float(distance),
                }
                for chunk_id, document, metadata, distance in zip(
                    ids, documents, metadatas, distances
                )
            ]
        except Exception:
            raise KnowledgeVectorStoreError() from None

from datetime import date, datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator


class KnowledgeIngestRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    source_url: str = Field(min_length=12, max_length=2000)
    relative_path: str | None = Field(default=None, min_length=1, max_length=500)
    title: str | None = Field(default=None, min_length=1, max_length=500)
    publication_date: date | None = None

    @model_validator(mode="after")
    def local_path_has_provenance(self) -> "KnowledgeIngestRequest":
        if self.relative_path is None and (
            self.title is not None or self.publication_date is not None
        ):
            raise ValueError(
                "Title and publication_date are only accepted for local documents"
            )
        return self


class KnowledgeDocumentResponse(BaseModel):
    id: str
    title: str
    publisher: str
    source_url: str
    document_type: Literal["web_page", "pdf", "text"]
    jurisdiction: str
    publication_date: date | None
    retrieved_at: datetime
    content_hash: str | None
    ingestion_status: Literal["ingesting", "indexed", "failed"]
    chunk_count: int
    embedding_model: str | None
    safe_error: str | None
    created_at: datetime
    updated_at: datetime


class KnowledgeChunkMetadata(BaseModel):
    id: str
    document_id: str
    title: str
    publisher: str
    source_url: str
    jurisdiction: str
    document_type: str
    content_hash: str
    embedding_model: str
    section_heading: str | None
    page_number: int | None
    chunk_index: int
    character_count: int


class KnowledgeDocumentDetail(KnowledgeDocumentResponse):
    chunks: list[KnowledgeChunkMetadata]


class KnowledgeIngestResponse(BaseModel):
    document: KnowledgeDocumentResponse
    already_indexed: bool
    chunks_embedded: int
    embeddings_reused: int


class KnowledgeDeleteResponse(BaseModel):
    id: str
    deleted: bool

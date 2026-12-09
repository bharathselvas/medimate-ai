from datetime import date, datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field


class ChatSessionCreate(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    title: str = Field(default="New conversation", min_length=1, max_length=120)


class ChatMessageCreate(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    content: str = Field(min_length=1, max_length=4000)
    client_request_id: UUID | None = None


class ChatSourceReference(BaseModel):
    citation_id: str
    document_id: str
    title: str
    source_name: str
    source_url: str
    jurisdiction: str | None = None
    publication_date: date | None = None
    chunk_id: str
    similarity_score: float
    cosine_distance: float


class ChatMessageResponse(BaseModel):
    id: int
    session_id: int
    role: Literal["user", "assistant"]
    content: str
    created_at: datetime
    context_used: list[str] | None = None
    sources: list[ChatSourceReference] = Field(default_factory=list)
    rag_performed: bool = False
    knowledge_found: bool = False
    safety_notice: str | None = None


class ChatSessionSummary(BaseModel):
    id: int
    title: str
    created_at: datetime
    updated_at: datetime
    is_active: bool
    message_count: int


class ChatSessionResponse(ChatSessionSummary):
    messages: list[ChatMessageResponse]


class ChatTurnResponse(BaseModel):
    session_id: int
    user_message: ChatMessageResponse
    assistant_message: ChatMessageResponse
    created_at: datetime
    context_used: list[str]
    sources: list[ChatSourceReference] = Field(default_factory=list)
    rag_performed: bool = False
    knowledge_found: bool = False
    safety_notice: str | None = None

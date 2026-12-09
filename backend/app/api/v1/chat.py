from fastapi import APIRouter, Depends, Request, Response, status
from sqlalchemy.orm import Session

from app.api.dependencies import (
    get_gemini_service,
    get_knowledge_retrieval_service,
)
from app.database.session import get_db
from app.schemas.chat import (
    ChatMessageCreate,
    ChatMessageResponse,
    ChatSessionCreate,
    ChatSessionResponse,
    ChatSessionSummary,
    ChatTurnResponse,
)
from app.services.chat import (
    ChatRateLimiter,
    create_session,
    delete_session,
    get_session,
    list_sessions,
    send_message,
)
from app.services.gemini import GeminiService
from app.services.knowledge_retrieval import KnowledgeRetrievalService

router = APIRouter(prefix="/chat", tags=["chat"])


def _check_message_limit(request: Request) -> None:
    limiter: ChatRateLimiter = request.app.state.chat_rate_limiter
    client_key = request.client.host if request.client else "unknown"
    limiter.check(client_key)


@router.post(
    "/sessions",
    response_model=ChatSessionSummary,
    status_code=status.HTTP_201_CREATED,
)
def create_chat_session(
    values: ChatSessionCreate,
    db: Session = Depends(get_db),
) -> ChatSessionSummary:
    return create_session(db, values.title)


@router.get("/sessions", response_model=list[ChatSessionSummary])
def read_chat_sessions(
    db: Session = Depends(get_db),
) -> list[ChatSessionSummary]:
    return list_sessions(db)


@router.get(
    "/sessions/{session_id}",
    response_model=ChatSessionResponse,
)
def read_chat_session(
    session_id: int,
    db: Session = Depends(get_db),
) -> ChatSessionResponse:
    return get_session(db, session_id)


@router.delete(
    "/sessions/{session_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
def remove_chat_session(
    session_id: int,
    db: Session = Depends(get_db),
) -> Response:
    delete_session(db, session_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post(
    "/sessions/{session_id}/messages",
    response_model=ChatTurnResponse,
    dependencies=[Depends(_check_message_limit)],
)
async def send_chat_message(
    session_id: int,
    values: ChatMessageCreate,
    db: Session = Depends(get_db),
    gemini_service: GeminiService = Depends(get_gemini_service),
    retrieval_service: KnowledgeRetrievalService = Depends(
        get_knowledge_retrieval_service
    ),
) -> ChatTurnResponse:
    return await send_message(
        db,
        session_id,
        values.content,
        values.client_request_id,
        gemini_service,
        retrieval_service,
    )


@router.get(
    "/sessions/{session_id}/messages",
    response_model=list[ChatMessageResponse],
)
def read_chat_messages(
    session_id: int,
    db: Session = Depends(get_db),
) -> list[ChatMessageResponse]:
    return get_session(db, session_id).messages

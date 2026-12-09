from fastapi import APIRouter, Depends, Request, Response, status
from sqlalchemy.orm import Session

from app.api.dependencies import get_knowledge_service
from app.config import Settings
from app.database.session import get_db
from app.schemas.knowledge import (
    KnowledgeDocumentDetail,
    KnowledgeDocumentResponse,
    KnowledgeIngestRequest,
    KnowledgeIngestResponse,
)
from app.services.knowledge import (
    KnowledgeIngestionService,
    resolve_api_ingest_path,
)

router = APIRouter(prefix="/knowledge/documents", tags=["medical knowledge"])


@router.get("", response_model=list[KnowledgeDocumentResponse])
def list_knowledge_documents(
    db: Session = Depends(get_db),
    service: KnowledgeIngestionService = Depends(get_knowledge_service),
) -> list[KnowledgeDocumentResponse]:
    return service.list_documents(db)


@router.post(
    "/ingest",
    response_model=KnowledgeIngestResponse,
    status_code=status.HTTP_201_CREATED,
)
async def ingest_knowledge_document(
    values: KnowledgeIngestRequest,
    request: Request,
    db: Session = Depends(get_db),
    service: KnowledgeIngestionService = Depends(get_knowledge_service),
) -> KnowledgeIngestResponse:
    app_settings: Settings = request.app.state.settings
    if values.relative_path is not None:
        path = resolve_api_ingest_path(
            values.relative_path,
            app_settings.data_directory,
        )
        return await service.ingest_local_file(
            db,
            path,
            source_url=values.source_url,
            title=values.title,
            publication_date=values.publication_date,
        )
    return await service.ingest_url(db, values.source_url)


@router.get("/{document_id}", response_model=KnowledgeDocumentDetail)
def get_knowledge_document(
    document_id: str,
    db: Session = Depends(get_db),
    service: KnowledgeIngestionService = Depends(get_knowledge_service),
) -> KnowledgeDocumentDetail:
    return service.get_document(db, document_id)


@router.delete(
    "/{document_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
def delete_knowledge_document(
    document_id: str,
    db: Session = Depends(get_db),
    service: KnowledgeIngestionService = Depends(get_knowledge_service),
) -> Response:
    service.delete_document(db, document_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

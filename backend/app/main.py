import logging
from contextlib import asynccontextmanager
from threading import Lock
from typing import AsyncIterator

from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from app.config import Settings, settings
from app.database.session import engine
from app.api.router import router as api_router
from app.services.errors import (
    ChatRateLimitError,
    ConflictError,
    GeminiError,
    InvalidDataError,
    KnowledgeDocumentError,
    KnowledgeVectorStoreError,
    NotFoundError,
)
from app.services.gemini import GeminiService
from app.services.chat import ChatRateLimiter
from app.services.drug_data_providers import (
    PersistedInteractionProvider,
    RxNormProvider,
)
from app.services.drug_safety import DrugSafetyService
from app.services.medication_identity import MedicationIdentityService
from app.services.safety_assessment import MedicationSafetyAssessmentService

logger = logging.getLogger(__name__)
API_VERSION = "0.1.0"


class HealthResponse(BaseModel):
    status: str
    app_name: str
    version: str


@asynccontextmanager
async def lifespan(application: FastAPI) -> AsyncIterator[None]:
    gemini_service = GeminiService(application.state.settings)
    application.state.gemini_service = gemini_service
    try:
        await gemini_service.startup()
        yield
    finally:
        await gemini_service.close()
        engine.dispose()


def create_app(app_settings: Settings = settings) -> FastAPI:
    application = FastAPI(
        title=app_settings.app_name,
        version=API_VERSION,
        lifespan=lifespan,
    )
    application.state.settings = app_settings
    application.state.knowledge_service_lock = Lock()
    application.state.chat_rate_limiter = ChatRateLimiter(
        app_settings.chat_rate_limit_requests_per_minute
    )
    rxnorm_provider = RxNormProvider(
        base_url=app_settings.rxnorm_api_base_url,
        timeout_seconds=app_settings.rxnorm_api_timeout_seconds,
    )
    application.state.medication_identity_service = MedicationIdentityService(
        rxnorm_provider
    )
    application.state.drug_safety_service = DrugSafetyService(
        rxnorm_provider,
        PersistedInteractionProvider(),
    )
    application.state.safety_assessment_service = MedicationSafetyAssessmentService(
        rxnorm_provider,
        application.state.drug_safety_service,
    )
    application.add_middleware(
        CORSMiddleware,
        allow_origins=app_settings.cors_origins,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @application.exception_handler(HTTPException)
    async def handle_http_error(_: Request, exc: HTTPException) -> JSONResponse:
        message = exc.detail if isinstance(exc.detail, str) else "Request failed"
        return JSONResponse(
            status_code=exc.status_code,
            content={"error": {"code": "http_error", "message": message}},
            headers=exc.headers,
        )

    @application.exception_handler(RequestValidationError)
    async def handle_validation_error(
        _: Request, __: RequestValidationError
    ) -> JSONResponse:
        return JSONResponse(
            status_code=422,
            content={
                "error": {
                    "code": "validation_error",
                    "message": "Request validation failed",
                }
            },
        )

    @application.exception_handler(Exception)
    async def handle_unexpected_error(_: Request, __: Exception) -> JSONResponse:
        logger.error("Unhandled application exception")
        return JSONResponse(
            status_code=500,
            content={
                "error": {
                    "code": "internal_server_error",
                    "message": "An unexpected error occurred",
                }
            },
        )

    @application.exception_handler(NotFoundError)
    async def handle_not_found(_: Request, exc: NotFoundError) -> JSONResponse:
        return JSONResponse(
            status_code=404,
            content={"error": {"code": "not_found", "message": str(exc)}},
        )

    @application.exception_handler(ConflictError)
    async def handle_conflict(_: Request, exc: ConflictError) -> JSONResponse:
        return JSONResponse(
            status_code=409,
            content={"error": {"code": "conflict", "message": str(exc)}},
        )

    @application.exception_handler(InvalidDataError)
    async def handle_invalid_data(_: Request, exc: InvalidDataError) -> JSONResponse:
        return JSONResponse(
            status_code=422,
            content={"error": {"code": "validation_error", "message": str(exc)}},
        )

    @application.exception_handler(KnowledgeDocumentError)
    async def handle_knowledge_document_error(
        _: Request, exc: KnowledgeDocumentError
    ) -> JSONResponse:
        return JSONResponse(
            status_code=422,
            content={
                "error": {
                    "code": exc.safe_code,
                    "message": str(exc),
                }
            },
        )

    @application.exception_handler(KnowledgeVectorStoreError)
    async def handle_knowledge_store_error(
        _: Request, exc: KnowledgeVectorStoreError
    ) -> JSONResponse:
        logger.error("Medical knowledge vector store operation failed")
        return JSONResponse(
            status_code=503,
            content={
                "error": {
                    "code": "knowledge_vector_store_unavailable",
                    "message": str(exc),
                }
            },
        )

    @application.exception_handler(ChatRateLimitError)
    async def handle_chat_rate_limit(
        _: Request, exc: ChatRateLimitError
    ) -> JSONResponse:
        return JSONResponse(
            status_code=429,
            content={"error": {"code": "chat_rate_limited", "message": str(exc)}},
            headers={"Retry-After": "60"},
        )

    @application.exception_handler(GeminiError)
    async def handle_gemini_error(_: Request, exc: GeminiError) -> JSONResponse:
        return JSONResponse(
            status_code=exc.status_code,
            content={
                "error": {
                    "code": exc.error_code,
                    "message": str(exc),
                }
            },
        )

    @application.get("/health", response_model=HealthResponse, tags=["health"])
    async def health() -> HealthResponse:
        return HealthResponse(
            status="ok",
            app_name=app_settings.app_name,
            version=API_VERSION,
        )

    application.include_router(api_router)
    return application


app = create_app()


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=settings.api_host,
        port=settings.api_port,
        reload=settings.app_env == "development",
    )

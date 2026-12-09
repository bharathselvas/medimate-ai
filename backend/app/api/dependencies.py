from fastapi import Request

from app.services.knowledge import KnowledgeIngestionService
from app.services.knowledge_retrieval import KnowledgeRetrievalService
from app.services.knowledge_vectors import KnowledgeVectorStore
from app.services.gemini import GeminiService
from app.services.drug_safety import DrugSafetyService
from app.services.medication_identity import MedicationIdentityService
from app.services.safety_assessment import MedicationSafetyAssessmentService


def get_gemini_service(request: Request) -> GeminiService:
    return request.app.state.gemini_service


def get_medication_identity_service(
    request: Request,
) -> MedicationIdentityService:
    return request.app.state.medication_identity_service


def get_drug_safety_service(request: Request) -> DrugSafetyService:
    return request.app.state.drug_safety_service


def get_safety_assessment_service(
    request: Request,
) -> MedicationSafetyAssessmentService:
    return request.app.state.safety_assessment_service


def get_knowledge_vector_store(request: Request) -> KnowledgeVectorStore:
    store = getattr(request.app.state, "knowledge_vector_store", None)
    if store is not None:
        return store
    with request.app.state.knowledge_service_lock:
        store = getattr(request.app.state, "knowledge_vector_store", None)
        if store is None:
            store = KnowledgeVectorStore(request.app.state.settings.data_directory)
            request.app.state.knowledge_vector_store = store
    return store


def get_knowledge_service(request: Request) -> KnowledgeIngestionService:
    service = getattr(request.app.state, "knowledge_service", None)
    if service is not None:
        return service
    store = get_knowledge_vector_store(request)
    with request.app.state.knowledge_service_lock:
        service = getattr(request.app.state, "knowledge_service", None)
        if service is None:
            service = KnowledgeIngestionService(
                request.app.state.settings,
                request.app.state.gemini_service,
                store,
            )
            request.app.state.knowledge_service = service
    return service


def get_knowledge_retrieval_service(
    request: Request,
) -> KnowledgeRetrievalService:
    service = getattr(request.app.state, "knowledge_retrieval_service", None)
    if service is not None:
        return service
    store = get_knowledge_vector_store(request)
    with request.app.state.knowledge_service_lock:
        service = getattr(request.app.state, "knowledge_retrieval_service", None)
        if service is None:
            service = KnowledgeRetrievalService(
                request.app.state.settings,
                request.app.state.gemini_service,
                store,
            )
            request.app.state.knowledge_retrieval_service = service
    return service

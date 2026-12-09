from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.orm import Session

from app.api.dependencies import (
    get_drug_safety_service,
    get_medication_identity_service,
    get_safety_assessment_service,
)
from app.database.session import get_db
from app.schemas.drug_safety import (
    DrugInteractionLookupResponse,
    DrugSafetyProviderStatusResponse,
    MedicationSafetyAssessmentResponse,
    MedicationIdentityLookupResponse,
    MedicationIdentityResolveRequest,
    MedicationIdentityResolutionResponse,
)
from app.services.drug_safety import DrugSafetyService
from app.services.medication_identity import MedicationIdentityService
from app.services.safety_assessment import MedicationSafetyAssessmentService

router = APIRouter(prefix="/safety", tags=["medication safety foundation"])


@router.get(
    "/assessment",
    response_model=MedicationSafetyAssessmentResponse,
    tags=["medication safety assessment"],
)
async def read_safety_assessment(
    db: Session = Depends(get_db),
    service: MedicationSafetyAssessmentService = Depends(get_safety_assessment_service),
) -> MedicationSafetyAssessmentResponse:
    return await service.assess(db)


@router.get(
    "/identities/lookup",
    response_model=MedicationIdentityLookupResponse,
)
async def lookup_medication_identity(
    name: str = Query(min_length=1, max_length=200),
    strength: str | None = Query(default=None, max_length=200),
    dosage_form: str | None = Query(default=None, max_length=100),
    route: str | None = Query(default=None, max_length=100),
    service: MedicationIdentityService = Depends(get_medication_identity_service),
) -> MedicationIdentityLookupResponse:
    return await service.lookup(
        name=name,
        strength=strength,
        dosage_form=dosage_form,
        route=route,
    )


@router.post(
    "/medications/{medication_id}/identity-resolution",
    response_model=MedicationIdentityResolutionResponse,
)
async def normalize_medication_record(
    medication_id: int,
    values: MedicationIdentityResolveRequest | None = None,
    db: Session = Depends(get_db),
    service: MedicationIdentityService = Depends(get_medication_identity_service),
) -> MedicationIdentityResolutionResponse:
    return await service.resolve_medication_record(
        db,
        medication_id,
        dosage_form=values.dosage_form if values else None,
    )


@router.get(
    "/medications/{medication_id}/identity-resolution",
    response_model=MedicationIdentityResolutionResponse,
)
def read_medication_identity_resolution(
    medication_id: int,
    db: Session = Depends(get_db),
    service: MedicationIdentityService = Depends(get_medication_identity_service),
) -> MedicationIdentityResolutionResponse:
    return service.get_saved_resolution(db, medication_id)


@router.get(
    "/providers",
    response_model=DrugSafetyProviderStatusResponse,
)
async def read_drug_safety_provider_status(
    db: Session = Depends(get_db),
    service: DrugSafetyService = Depends(get_drug_safety_service),
) -> DrugSafetyProviderStatusResponse:
    return await service.provider_status(db)


@router.get(
    "/interactions",
    response_model=DrugInteractionLookupResponse,
)
async def lookup_drug_interactions(
    rxnorm_id: list[str] = Query(
        alias="rxnorm_id",
        min_length=2,
        max_length=20,
    ),
    db: Session = Depends(get_db),
    service: DrugSafetyService = Depends(get_drug_safety_service),
) -> DrugInteractionLookupResponse:
    if any(not identifier.isdigit() for identifier in rxnorm_id):
        raise HTTPException(
            status_code=422,
            detail="rxnorm_id values must contain only digits",
        )
    return await service.lookup_interactions(db, rxnorm_id)

from fastapi import APIRouter, Depends, Query, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.medication import (
    MedicationCreate,
    MedicationResponse,
    MedicationStatus,
    MedicationStatusUpdate,
    MedicationUpdate,
)
from app.services.medications import (
    create_medication,
    get_medication,
    list_medications,
    update_medication,
    update_medication_status,
)

router = APIRouter(prefix="/medications", tags=["medications"])


@router.get("", response_model=list[MedicationResponse])
def read_medications(
    status_filter: MedicationStatus | None = Query(default=None, alias="status"),
    search: str | None = Query(default=None, max_length=200),
    db: Session = Depends(get_db),
) -> list[MedicationResponse]:
    return list_medications(db, status=status_filter, search=search)


@router.post(
    "",
    response_model=MedicationResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_medication(
    values: MedicationCreate,
    db: Session = Depends(get_db),
) -> MedicationResponse:
    return create_medication(db, values)


@router.get("/{medication_id}", response_model=MedicationResponse)
def read_medication(
    medication_id: int,
    db: Session = Depends(get_db),
) -> MedicationResponse:
    return get_medication(db, medication_id)


@router.put("/{medication_id}", response_model=MedicationResponse)
def change_medication(
    medication_id: int,
    values: MedicationUpdate,
    db: Session = Depends(get_db),
) -> MedicationResponse:
    return update_medication(db, medication_id, values)


@router.patch("/{medication_id}/status", response_model=MedicationResponse)
def change_medication_status(
    medication_id: int,
    values: MedicationStatusUpdate,
    db: Session = Depends(get_db),
) -> MedicationResponse:
    return update_medication_status(db, medication_id, values)

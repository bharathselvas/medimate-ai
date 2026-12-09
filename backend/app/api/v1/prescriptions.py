from pathlib import Path

from fastapi import APIRouter, Depends, File, Request, UploadFile, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.prescription import (
    PrescriptionItemResponse,
    PrescriptionItemReview,
    PrescriptionListItem,
    PrescriptionResponse,
    PrescriptionUploadResponse,
)
from app.services.errors import InvalidDataError
from app.api.dependencies import get_gemini_service
from app.services.gemini import GeminiService
from app.services.prescription_images import MAX_PRESCRIPTION_IMAGE_BYTES
from app.services.prescriptions import (
    confirm_prescription,
    create_prescription,
    extract_prescription,
    get_prescription,
    list_prescriptions,
    reject_prescription,
    review_prescription_item,
)

router = APIRouter(prefix="/prescriptions", tags=["prescriptions"])


def _data_directory(request: Request) -> Path:
    return request.app.state.settings.data_directory


@router.get("", response_model=list[PrescriptionListItem])
def read_prescriptions(
    db: Session = Depends(get_db),
) -> list[PrescriptionListItem]:
    return list_prescriptions(db)


@router.post(
    "",
    response_model=PrescriptionUploadResponse,
    status_code=status.HTTP_201_CREATED,
)
async def upload_prescription(
    request: Request,
    file: UploadFile = File(...),
    db: Session = Depends(get_db),
) -> PrescriptionUploadResponse:
    content = await file.read(MAX_PRESCRIPTION_IMAGE_BYTES + 1)
    if len(content) > MAX_PRESCRIPTION_IMAGE_BYTES:
        raise InvalidDataError("Prescription images must be 10 MB or smaller")
    return create_prescription(
        db,
        content,
        file.filename,
        _data_directory(request),
    )


@router.get("/{prescription_id}", response_model=PrescriptionResponse)
def read_prescription(
    prescription_id: int,
    db: Session = Depends(get_db),
) -> PrescriptionResponse:
    return get_prescription(db, prescription_id)


@router.post(
    "/{prescription_id}/extract",
    response_model=PrescriptionResponse,
)
async def run_prescription_extraction(
    prescription_id: int,
    request: Request,
    db: Session = Depends(get_db),
    gemini_service: GeminiService = Depends(get_gemini_service),
) -> PrescriptionResponse:
    return await extract_prescription(
        db,
        prescription_id,
        _data_directory(request),
        gemini_service,
    )


@router.put(
    "/{prescription_id}/items/{item_id}",
    response_model=PrescriptionItemResponse,
)
def change_prescription_item(
    prescription_id: int,
    item_id: int,
    values: PrescriptionItemReview,
    db: Session = Depends(get_db),
) -> PrescriptionItemResponse:
    return review_prescription_item(db, prescription_id, item_id, values)


@router.post(
    "/{prescription_id}/confirm",
    response_model=PrescriptionResponse,
)
def confirm_reviewed_prescription(
    prescription_id: int,
    db: Session = Depends(get_db),
) -> PrescriptionResponse:
    return confirm_prescription(db, prescription_id)


@router.post(
    "/{prescription_id}/reject",
    response_model=PrescriptionResponse,
)
def reject_reviewed_prescription(
    prescription_id: int,
    db: Session = Depends(get_db),
) -> PrescriptionResponse:
    return reject_prescription(db, prescription_id)

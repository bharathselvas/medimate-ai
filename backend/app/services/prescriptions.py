from decimal import Decimal, InvalidOperation
from pathlib import Path

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, selectinload

from app.database.types import utc_now
from app.models import (
    Medication,
    Prescription,
    PrescriptionExtraction as ExtractionAttempt,
    PrescriptionItem,
)
from app.schemas.prescription import (
    ActiveIngredient,
    PrescriptionExtraction,
    PrescriptionItemResponse,
    PrescriptionItemReview,
    PrescriptionListItem,
    PrescriptionResponse,
    PrescriptionUploadResponse,
)
from app.services.errors import (
    ConflictError,
    InvalidDataError,
    NotFoundError,
)
from app.services.gemini import GeminiService
from app.services.prescription_images import (
    MAX_PRESCRIPTION_IMAGE_BYTES,
    read_image,
    store_image,
)


def _item_response(item: PrescriptionItem) -> PrescriptionItemResponse:
    ingredients = (
        [
            ActiveIngredient.model_validate(ingredient)
            for ingredient in item.active_ingredients
        ]
        if item.active_ingredients
        else None
    )
    return PrescriptionItemResponse(
        id=item.id,
        prescription_id=item.prescription_id,
        medicine_name=item.medicine_name,
        generic_name=item.generic_name,
        active_ingredients=ingredients,
        strength=item.strength,
        dosage=item.dosage,
        dosage_unit=item.dosage_unit,
        route=item.route,
        frequency=item.frequency,
        duration_days=item.duration_days,
        instructions=item.instructions,
        ambiguous_fields=item.ambiguous_fields or [],
        extraction_confidence=item.extraction_confidence,
        verification_status=item.verification_status,
        user_corrected=item.user_corrected,
        medication_id=item.medication.id if item.medication is not None else None,
        created_at=item.created_at,
    )


def _prescription_statement():
    return select(Prescription).options(
        selectinload(Prescription.items).selectinload(
            PrescriptionItem.medication
        )
    )


def _prescription_response(
    prescription: Prescription,
) -> PrescriptionResponse:
    return PrescriptionResponse(
        id=prescription.id,
        original_filename=prescription.original_filename,
        status=prescription.status,
        extraction_status=prescription.extraction_status,
        extracted_text=prescription.extracted_text,
        doctor_name=prescription.doctor_name,
        prescription_date=prescription.prescription_date,
        healthcare_facility=prescription.healthcare_facility,
        ambiguous_fields=prescription.ambiguous_fields or [],
        uploaded_at=prescription.uploaded_at,
        processed_at=prescription.processed_at,
        notes=prescription.notes,
        items=[_item_response(item) for item in prescription.items],
    )


def create_prescription(
    db: Session,
    content: bytes,
    original_filename: str | None,
    data_directory: Path,
) -> PrescriptionUploadResponse:
    filename = original_filename or "prescription-image"
    if len(filename) > 255:
        raise InvalidDataError("The uploaded filename must be 255 characters or fewer")

    image_path = store_image(content, data_directory)
    prescription = Prescription(
        original_image_path=str(image_path),
        original_filename=filename,
        status="pending_review",
        extraction_status="not_started",
    )
    try:
        db.add(prescription)
        db.commit()
        db.refresh(prescription)
    except Exception:
        db.rollback()
        image_path.unlink(missing_ok=True)
        raise

    return PrescriptionUploadResponse(
        id=prescription.id,
        original_filename=prescription.original_filename,
        status=prescription.status,
        extraction_status=prescription.extraction_status,
        uploaded_at=prescription.uploaded_at,
    )


def list_prescriptions(db: Session) -> list[PrescriptionListItem]:
    prescriptions = db.scalars(
        _prescription_statement().order_by(
            Prescription.uploaded_at.desc(), Prescription.id.desc()
        )
    ).all()
    return [
        PrescriptionListItem(
            id=prescription.id,
            original_filename=prescription.original_filename,
            status=prescription.status,
            extraction_status=prescription.extraction_status,
            uploaded_at=prescription.uploaded_at,
            processed_at=prescription.processed_at,
            item_count=len(prescription.items),
        )
        for prescription in prescriptions
    ]


def get_prescription(db: Session, prescription_id: int) -> PrescriptionResponse:
    prescription = db.scalar(
        _prescription_statement().where(Prescription.id == prescription_id)
    )
    if prescription is None:
        raise NotFoundError("Prescription not found")
    return _prescription_response(prescription)


def _claim_extraction(
    db: Session, prescription_id: int, model_name: str
) -> tuple[int | None, PrescriptionResponse | None]:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.get(Prescription, prescription_id)
        if prescription is None:
            raise NotFoundError("Prescription not found")
        if prescription.status != "pending_review":
            raise ConflictError("Only pending prescriptions can be extracted")
        if prescription.extraction_status == "completed":
            db.commit()
            return None, get_prescription(db, prescription_id)
        if prescription.extraction_status == "pending":
            raise ConflictError("Prescription extraction is already in progress")

        prescription.extraction_status = "pending"
        prescription.processed_at = None
        attempt = ExtractionAttempt(
            prescription_id=prescription.id,
            model_name=model_name,
            status="pending",
        )
        db.add(attempt)
        db.commit()
        db.refresh(attempt)
        return attempt.id, None
    except Exception:
        db.rollback()
        raise


def _mark_extraction_failed(
    db: Session,
    prescription_id: int,
    attempt_id: int,
    error_code: str,
) -> None:
    db.rollback()
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.get(Prescription, prescription_id)
        attempt = db.get(ExtractionAttempt, attempt_id)
        if prescription is not None and attempt is not None:
            attempt.status = "failed"
            attempt.error_code = error_code[:64]
            if prescription.extraction_status == "pending":
                prescription.extraction_status = "failed"
                prescription.processed_at = utc_now()
        db.commit()
    except Exception:
        db.rollback()
        raise


def _persist_extraction(
    db: Session,
    prescription_id: int,
    attempt_id: int,
    extraction: PrescriptionExtraction,
) -> PrescriptionResponse:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.get(Prescription, prescription_id)
        attempt = db.get(ExtractionAttempt, attempt_id)
        if prescription is None:
            raise NotFoundError("Prescription not found")
        if attempt is None:
            raise ConflictError("Prescription extraction attempt is unavailable")
        if (
            prescription.status != "pending_review"
            or prescription.extraction_status != "pending"
            or attempt.status != "pending"
        ):
            raise ConflictError("Prescription is no longer available for extraction")

        prescription.extracted_text = extraction.raw_text or None
        prescription.doctor_name = extraction.doctor_name
        prescription.prescription_date = extraction.prescription_date
        prescription.healthcare_facility = extraction.healthcare_facility
        prescription.ambiguous_fields = extraction.ambiguous_fields
        prescription.extraction_status = "completed"
        prescription.processed_at = utc_now()
        attempt.status = "completed"
        attempt.response_json = extraction.model_dump(mode="json")

        for extracted_item in extraction.medicines:
            db.add(
                PrescriptionItem(
                    prescription_id=prescription.id,
                    medicine_name=extracted_item.medicine_name,
                    generic_name=extracted_item.generic_name,
                    active_ingredients=(
                        [
                            ingredient.model_dump(mode="json")
                            for ingredient in extracted_item.active_ingredients
                        ]
                        if extracted_item.active_ingredients is not None
                        else None
                    ),
                    strength=extracted_item.strength,
                    dosage=extracted_item.dosage,
                    dosage_unit=extracted_item.dosage_unit,
                    route=extracted_item.route,
                    frequency=extracted_item.frequency,
                    duration_days=extracted_item.duration_days,
                    instructions=extracted_item.instructions,
                    ambiguous_fields=extracted_item.ambiguous_fields,
                    extraction_confidence=extracted_item.extraction_confidence,
                    verification_status="needs_review",
                    user_corrected=False,
                )
            )
        db.commit()
    except Exception:
        db.rollback()
        raise
    return get_prescription(db, prescription_id)


async def extract_prescription(
    db: Session,
    prescription_id: int,
    data_directory: Path,
    gemini_service: GeminiService,
) -> PrescriptionResponse:
    attempt_id, existing_response = _claim_extraction(
        db, prescription_id, gemini_service.model_name
    )
    if existing_response is not None:
        return existing_response
    assert attempt_id is not None

    try:
        prescription = db.get(Prescription, prescription_id)
        if prescription is None:
            raise NotFoundError("Prescription not found")
        image_path = prescription.original_image_path
        db.commit()
        image_bytes, mime_type = read_image(
            image_path, data_directory
        )
        if len(image_bytes) > MAX_PRESCRIPTION_IMAGE_BYTES:
            raise InvalidDataError("The stored prescription image is too large")
        extraction = await gemini_service.extract_prescription(
            image_bytes, mime_type
        )
    except Exception as exc:
        error_code = (
            "image_unavailable"
            if isinstance(exc, InvalidDataError)
            else getattr(exc, "error_code", "extraction_failed")
        )
        _mark_extraction_failed(
            db, prescription_id, attempt_id, str(error_code)
        )
        raise

    try:
        return _persist_extraction(
            db, prescription_id, attempt_id, extraction
        )
    except Exception:
        _mark_extraction_failed(
            db, prescription_id, attempt_id, "persistence_failed"
        )
        raise


def review_prescription_item(
    db: Session,
    prescription_id: int,
    item_id: int,
    values: PrescriptionItemReview,
) -> PrescriptionItemResponse:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.get(Prescription, prescription_id)
        if prescription is None:
            raise NotFoundError("Prescription not found")
        if (
            prescription.status != "pending_review"
            or prescription.extraction_status != "completed"
        ):
            raise ConflictError("Prescription items are not available for review")

        item = db.scalar(
            select(PrescriptionItem).where(
                PrescriptionItem.id == item_id,
                PrescriptionItem.prescription_id == prescription_id,
            )
        )
        if item is None:
            raise NotFoundError("Prescription item not found")

        provided_fields = values.model_fields_set - {"verification_status"}
        medicine_name = (
            values.medicine_name
            if "medicine_name" in provided_fields
            else item.medicine_name
        )
        if values.verification_status == "verified" and not medicine_name:
            raise InvalidDataError(
                "A verified item must have a medicine name"
            )

        for field in provided_fields:
            value = getattr(values, field)
            if field == "active_ingredients" and value is not None:
                value = [
                    ingredient.model_dump(mode="json")
                    for ingredient in value
                ]
            setattr(item, field, value)
        item.verification_status = values.verification_status
        item.user_corrected = True

        db.commit()
        db.refresh(item)
    except Exception:
        db.rollback()
        raise
    return _item_response(item)


def _numeric_dosage(dosage: str | None) -> Decimal | None:
    if dosage is None:
        return None
    try:
        value = Decimal(dosage)
    except InvalidOperation:
        return None
    if (
        not value.is_finite()
        or value <= 0
        or value > Decimal("9999999.999")
    ):
        return None
    if len(value.as_tuple().digits) > 10 or value.as_tuple().exponent < -3:
        return None
    return value


def confirm_prescription(
    db: Session, prescription_id: int
) -> PrescriptionResponse:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.scalar(
            _prescription_statement().where(
                Prescription.id == prescription_id
            )
        )
        if prescription is None:
            raise NotFoundError("Prescription not found")
        if prescription.status == "confirmed":
            db.commit()
            return _prescription_response(prescription)
        if prescription.status != "pending_review":
            raise ConflictError("Rejected prescriptions cannot be confirmed")
        if prescription.extraction_status != "completed":
            raise ConflictError("Extract the prescription before confirming it")
        if not prescription.items:
            raise ConflictError("There are no extracted items to confirm")
        if any(item.verification_status == "needs_review" for item in prescription.items):
            raise ConflictError(
                "Review or reject every extracted medicine before confirming"
            )
        verified_items = [
            item
            for item in prescription.items
            if item.verification_status == "verified"
        ]
        if not verified_items:
            raise ConflictError("At least one medicine must be verified")

        for item in verified_items:
            if not item.medicine_name:
                raise ConflictError(
                    "A verified medicine must have a corrected medicine name"
                )
            if item.medication is not None:
                raise ConflictError(
                    "A medication already exists for a prescription item"
                )
            ingredients = (
                [
                    ActiveIngredient.model_validate(ingredient).model_dump(
                        mode="json"
                    )
                    for ingredient in item.active_ingredients
                ]
                if item.active_ingredients
                else None
            )
            medication = Medication(
                prescription_item=item,
                medicine_name=item.medicine_name,
                generic_name=item.generic_name,
                active_ingredients=ingredients,
                strength=item.strength,
                dosage=_numeric_dosage(item.dosage),
                dosage_unit=item.dosage_unit,
                route=item.route,
                frequency=item.frequency,
                instructions=item.instructions or "",
                start_date=None,
                end_date=None,
                status="active",
            )
            db.add(medication)

        prescription.status = "confirmed"
        db.commit()
    except IntegrityError:
        db.rollback()
        raise ConflictError(
            "Prescription confirmation conflicted with existing medication data"
        ) from None
    except Exception:
        db.rollback()
        raise
    return get_prescription(db, prescription_id)


def reject_prescription(
    db: Session, prescription_id: int
) -> PrescriptionResponse:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        prescription = db.scalar(
            _prescription_statement().where(
                Prescription.id == prescription_id
            )
        )
        if prescription is None:
            raise NotFoundError("Prescription not found")
        if prescription.status == "confirmed":
            raise ConflictError("Confirmed prescriptions cannot be rejected")
        if prescription.status == "rejected":
            db.commit()
            return _prescription_response(prescription)
        if prescription.extraction_status == "pending":
            raise ConflictError("Wait for prescription extraction to finish")

        prescription.status = "rejected"
        for item in prescription.items:
            item.verification_status = "rejected"
        db.commit()
    except Exception:
        db.rollback()
        raise
    return get_prescription(db, prescription_id)

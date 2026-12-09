from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import Medication
from app.schemas.medication import MedicationCreate, MedicationStatusUpdate, MedicationUpdate
from app.services.errors import NotFoundError


def list_medications(
    db: Session,
    *,
    status: str | None = None,
    search: str | None = None,
) -> list[Medication]:
    statement = select(Medication).order_by(Medication.id)
    if status is not None:
        statement = statement.where(Medication.status == status)
    if search is not None and search.strip():
        escaped_search = (
            search.strip()
            .replace("\\", "\\\\")
            .replace("%", "\\%")
            .replace("_", "\\_")
        )
        pattern = f"%{escaped_search}%"
        statement = statement.where(
            or_(
                Medication.medicine_name.ilike(pattern, escape="\\"),
                Medication.generic_name.ilike(pattern, escape="\\"),
            )
        )
    return list(db.scalars(statement).all())


def get_medication(db: Session, medication_id: int) -> Medication:
    medication = db.get(Medication, medication_id)
    if medication is None:
        raise NotFoundError("Medication not found")
    return medication


def create_medication(db: Session, values: MedicationCreate) -> Medication:
    medication = Medication(**values.model_dump())
    if medication.status == "discontinued":
        medication.discontinued_at = utc_now()
    db.add(medication)
    db.commit()
    db.refresh(medication)
    return medication


def update_medication(
    db: Session, medication_id: int, values: MedicationUpdate
) -> Medication:
    medication = get_medication(db, medication_id)
    for field, value in values.model_dump().items():
        setattr(medication, field, value)
    medication.updated_at = utc_now()
    db.commit()
    db.refresh(medication)
    return medication


def update_medication_status(
    db: Session,
    medication_id: int,
    values: MedicationStatusUpdate,
) -> Medication:
    medication = get_medication(db, medication_id)
    now = utc_now()
    if values.status == "discontinued":
        if medication.status != "discontinued" or medication.discontinued_at is None:
            medication.discontinued_at = now
    else:
        medication.discontinued_at = None
    medication.status = values.status
    medication.updated_at = now
    db.commit()
    db.refresh(medication)
    return medication

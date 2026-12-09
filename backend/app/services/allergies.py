from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Allergy
from app.schemas.allergy import AllergyWrite
from app.services.errors import NotFoundError
from app.services.names import ensure_name_available
from app.database.types import utc_now


def list_allergies(db: Session) -> list[Allergy]:
    return list(db.scalars(select(Allergy).order_by(Allergy.id)).all())


def create_allergy(db: Session, values: AllergyWrite) -> Allergy:
    ensure_name_available(db, Allergy, values.name, record_type="allergy")
    allergy = Allergy(**values.model_dump())
    db.add(allergy)
    db.commit()
    db.refresh(allergy)
    return allergy


def update_allergy(db: Session, allergy_id: int, values: AllergyWrite) -> Allergy:
    allergy = db.get(Allergy, allergy_id)
    if allergy is None:
        raise NotFoundError("Allergy not found")
    ensure_name_available(
        db,
        Allergy,
        values.name,
        exclude_id=allergy_id,
        record_type="allergy",
    )
    for field, value in values.model_dump().items():
        setattr(allergy, field, value)
    allergy.updated_at = utc_now()
    db.commit()
    db.refresh(allergy)
    return allergy


def delete_allergy(db: Session, allergy_id: int) -> None:
    allergy = db.get(Allergy, allergy_id)
    if allergy is None:
        raise NotFoundError("Allergy not found")
    db.delete(allergy)
    db.commit()

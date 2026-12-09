from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import Condition
from app.schemas.condition import ConditionWrite
from app.services.errors import NotFoundError
from app.services.names import ensure_name_available


def list_conditions(db: Session) -> list[Condition]:
    return list(db.scalars(select(Condition).order_by(Condition.id)).all())


def create_condition(db: Session, values: ConditionWrite) -> Condition:
    ensure_name_available(db, Condition, values.name, record_type="condition")
    condition = Condition(**values.model_dump())
    db.add(condition)
    db.commit()
    db.refresh(condition)
    return condition


def update_condition(
    db: Session, condition_id: int, values: ConditionWrite
) -> Condition:
    condition = db.get(Condition, condition_id)
    if condition is None:
        raise NotFoundError("Condition not found")
    ensure_name_available(
        db,
        Condition,
        values.name,
        exclude_id=condition_id,
        record_type="condition",
    )
    for field, value in values.model_dump().items():
        setattr(condition, field, value)
    condition.updated_at = utc_now()
    db.commit()
    db.refresh(condition)
    return condition


def delete_condition(db: Session, condition_id: int) -> None:
    condition = db.get(Condition, condition_id)
    if condition is None:
        raise NotFoundError("Condition not found")
    db.delete(condition)
    db.commit()

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Allergy, Condition
from app.services.errors import ConflictError

NamedHealthRecord = type[Allergy] | type[Condition]


def ensure_name_available(
    db: Session,
    model: NamedHealthRecord,
    name: str,
    *,
    exclude_id: int | None = None,
    record_type: str,
) -> None:
    records = db.execute(select(model.id, model.name)).all()
    normalized_name = name.casefold()
    if any(
        record_id != exclude_id and existing_name.casefold() == normalized_name
        for record_id, existing_name in records
    ):
        raise ConflictError(f"A {record_type} with this name already exists")

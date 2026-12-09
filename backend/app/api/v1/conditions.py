from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.condition import ConditionResponse, ConditionWrite
from app.services.conditions import (
    create_condition,
    delete_condition,
    list_conditions,
    update_condition,
)

router = APIRouter(prefix="/profile/conditions", tags=["conditions"])


@router.get("", response_model=list[ConditionResponse])
def read_conditions(db: Session = Depends(get_db)) -> list[ConditionResponse]:
    return list_conditions(db)


@router.post(
    "",
    response_model=ConditionResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_condition(
    values: ConditionWrite, db: Session = Depends(get_db)
) -> ConditionResponse:
    return create_condition(db, values)


@router.put("/{condition_id}", response_model=ConditionResponse)
def change_condition(
    condition_id: int,
    values: ConditionWrite,
    db: Session = Depends(get_db),
) -> ConditionResponse:
    return update_condition(db, condition_id, values)


@router.delete("/{condition_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_condition(
    condition_id: int, db: Session = Depends(get_db)
) -> Response:
    delete_condition(db, condition_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

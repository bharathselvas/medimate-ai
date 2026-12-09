from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.allergy import AllergyResponse, AllergyWrite
from app.services.allergies import (
    create_allergy,
    delete_allergy,
    list_allergies,
    update_allergy,
)

router = APIRouter(prefix="/profile/allergies", tags=["allergies"])


@router.get("", response_model=list[AllergyResponse])
def read_allergies(db: Session = Depends(get_db)) -> list[AllergyResponse]:
    return list_allergies(db)


@router.post(
    "",
    response_model=AllergyResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_allergy(
    values: AllergyWrite, db: Session = Depends(get_db)
) -> AllergyResponse:
    return create_allergy(db, values)


@router.put("/{allergy_id}", response_model=AllergyResponse)
def change_allergy(
    allergy_id: int,
    values: AllergyWrite,
    db: Session = Depends(get_db),
) -> AllergyResponse:
    return update_allergy(db, allergy_id, values)


@router.delete("/{allergy_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_allergy(allergy_id: int, db: Session = Depends(get_db)) -> Response:
    delete_allergy(db, allergy_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

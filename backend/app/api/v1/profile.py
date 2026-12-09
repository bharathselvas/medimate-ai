from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.profile import ProfileResponse, ProfileWrite
from app.services.profile import get_profile, upsert_profile

router = APIRouter(prefix="/profile", tags=["profile"])


@router.get("", response_model=ProfileResponse)
def read_profile(db: Session = Depends(get_db)) -> ProfileResponse:
    return get_profile(db)


@router.put("", response_model=ProfileResponse)
def write_profile(
    values: ProfileWrite,
    response: Response,
    db: Session = Depends(get_db),
) -> ProfileResponse:
    profile, created = upsert_profile(db, values)
    if created:
        response.status_code = status.HTTP_201_CREATED
    return profile

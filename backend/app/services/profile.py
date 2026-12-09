from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import Profile
from app.schemas.profile import ProfileWrite
from app.services.errors import ConflictError, NotFoundError


def get_profile(db: Session) -> Profile:
    profile = db.get(Profile, 1)
    if profile is None:
        raise NotFoundError("Personal profile not found")
    return profile


def upsert_profile(db: Session, values: ProfileWrite) -> tuple[Profile, bool]:
    profile = db.get(Profile, 1)
    created = profile is None

    if created:
        if db.scalar(select(Profile.id).limit(1)) is not None:
            raise ConflictError("A personal profile already exists")
        profile = Profile(**values.model_dump())
        db.add(profile)
    else:
        for field, value in values.model_dump().items():
            setattr(profile, field, value)
        profile.updated_at = utc_now()

    try:
        db.commit()
        db.refresh(profile)
    except IntegrityError:
        db.rollback()
        raise ConflictError("Profile conflicts with an existing profile") from None

    return profile, created

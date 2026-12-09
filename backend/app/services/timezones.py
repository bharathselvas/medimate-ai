from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from sqlalchemy.orm import Session

from app.models import Profile
from app.services.errors import InvalidDataError

DEFAULT_PROFILE_TIMEZONE = "UTC"


def get_profile_timezone(db: Session) -> ZoneInfo:
    profile = db.get(Profile, 1)
    timezone_name = (
        profile.timezone
        if profile is not None and profile.timezone
        else DEFAULT_PROFILE_TIMEZONE
    )
    try:
        return ZoneInfo(timezone_name)
    except (ValueError, ZoneInfoNotFoundError):
        raise InvalidDataError(
            "The configured profile timezone is invalid"
        ) from None


def local_datetime_to_utc(value: datetime, zone: ZoneInfo) -> datetime:
    if value.tzinfo is not None:
        raise ValueError("Local datetime must be naive before timezone conversion")

    valid_candidates: list[datetime] = []
    for fold in (0, 1):
        candidate = value.replace(tzinfo=zone, fold=fold)
        candidate_utc = candidate.astimezone(timezone.utc)
        round_trip = candidate_utc.astimezone(zone).replace(tzinfo=None)
        if round_trip == value and candidate_utc not in valid_candidates:
            valid_candidates.append(candidate_utc)

    if not valid_candidates:
        raise InvalidDataError(
            f"Scheduled local time {value.isoformat()} does not exist in {zone.key}"
        )

    return valid_candidates[0]


def _first_instant_of_local_date(day: date, zone: ZoneInfo) -> datetime:
    local_midnight = datetime.combine(day, time.min)
    try:
        return local_datetime_to_utc(local_midnight, zone)
    except InvalidDataError:
        for minute in range(1, 24 * 60):
            candidate = local_midnight + timedelta(minutes=minute)
            try:
                instant = local_datetime_to_utc(candidate, zone)
            except InvalidDataError:
                continue
            return instant
    raise InvalidDataError(f"No valid local time exists on {day.isoformat()}")


def local_date_range_to_utc(
    start_date: date, end_date: date, zone: ZoneInfo
) -> tuple[datetime, datetime]:
    start = _first_instant_of_local_date(start_date, zone)
    end = _first_instant_of_local_date(end_date + timedelta(days=1), zone)
    return start, end

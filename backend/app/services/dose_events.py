from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlalchemy.orm import Session, joinedload

from app.database.types import utc_now
from app.models import DoseEvent, Medication, Schedule
from app.schemas.dose_event import (
    DoseEventResponse,
    DoseEventStatusUpdate,
    DoseGenerationRequest,
)
from app.services.errors import InvalidDataError, NotFoundError
from app.services.stock import (
    apply_taken_dose_stock,
    begin_stock_write,
    reverse_taken_dose_stock,
)
from app.services.timezones import (
    get_profile_timezone,
    local_date_range_to_utc,
    local_datetime_to_utc,
)


def _event_statement():
    return select(DoseEvent).options(
        joinedload(DoseEvent.medication),
        joinedload(DoseEvent.schedule),
    )


def _to_response(event: DoseEvent, zone: ZoneInfo) -> DoseEventResponse:
    local_scheduled_at = event.scheduled_at.astimezone(zone)
    return DoseEventResponse(
        id=event.id,
        schedule_id=event.schedule_id,
        medication_id=event.medication_id,
        medicine_name=event.medication.medicine_name,
        scheduled_at=event.scheduled_at,
        scheduled_time=local_scheduled_at.timetz().replace(tzinfo=None),
        timezone=zone.key,
        dose_quantity=event.schedule.dose_quantity,
        dose_unit=event.schedule.dose_unit,
        status=event.status,
        actual_taken_at=event.actual_taken_at,
        notes=event.notes,
        created_at=event.created_at,
        updated_at=event.updated_at,
    )


def list_dose_events(
    db: Session,
    *,
    on_date: date | None = None,
    start_date: date | None = None,
    end_date: date | None = None,
    status: str | None = None,
    medication_id: int | None = None,
) -> list[DoseEventResponse]:
    if start_date is not None and end_date is not None and end_date < start_date:
        raise InvalidDataError("End date cannot be earlier than start date")

    zone = get_profile_timezone(db)
    statement = _event_statement().order_by(DoseEvent.scheduled_at, DoseEvent.id)

    if on_date is not None:
        start, end = local_date_range_to_utc(on_date, on_date, zone)
        statement = statement.where(
            DoseEvent.scheduled_at >= start,
            DoseEvent.scheduled_at < end,
        )
    if start_date is not None:
        start, _ = local_date_range_to_utc(start_date, start_date, zone)
        statement = statement.where(DoseEvent.scheduled_at >= start)
    if end_date is not None:
        _, end = local_date_range_to_utc(end_date, end_date, zone)
        statement = statement.where(DoseEvent.scheduled_at < end)
    if status is not None:
        statement = statement.where(DoseEvent.status == status)
    if medication_id is not None:
        statement = statement.where(DoseEvent.medication_id == medication_id)

    return [_to_response(event, zone) for event in db.scalars(statement).all()]


def get_dose_event(db: Session, event_id: int) -> DoseEventResponse:
    zone = get_profile_timezone(db)
    event = db.scalar(_event_statement().where(DoseEvent.id == event_id))
    if event is None:
        raise NotFoundError("Dose event not found")
    return _to_response(event, zone)


def update_dose_event_status(
    db: Session,
    event_id: int,
    values: DoseEventStatusUpdate,
) -> DoseEventResponse:
    begin_stock_write(db)
    try:
        event = db.get(DoseEvent, event_id)
        if event is None:
            raise NotFoundError("Dose event not found")

        schedule = db.get(Schedule, event.schedule_id)
        medication = db.get(Medication, event.medication_id)
        if schedule is None or medication is None:
            raise NotFoundError("Dose event medication or schedule not found")

        now = utc_now()
        if values.status == "taken":
            if event.status != "taken":
                apply_taken_dose_stock(db, event, schedule, medication)
            if values.actual_taken_at is not None:
                event.actual_taken_at = values.actual_taken_at
            elif event.status != "taken":
                event.actual_taken_at = now
        else:
            if event.status == "taken":
                reverse_taken_dose_stock(db, event, medication)
            event.actual_taken_at = None

        event.status = values.status
        event.updated_at = now
        db.commit()
        db.refresh(event)
    except Exception:
        db.rollback()
        raise
    return _to_response(event, get_profile_timezone(db))


def _matching_weekday(schedule: Schedule, occurrence_date: date) -> bool:
    return bool(schedule.days_of_week & (1 << occurrence_date.weekday()))


def generate_dose_events(
    db: Session, request: DoseGenerationRequest
) -> int:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")
    try:
        zone = get_profile_timezone(db)
        schedules = db.scalars(
            select(Schedule)
            .join(Medication, Schedule.medication_id == Medication.id)
            .where(
                Schedule.is_active.is_(True),
                Medication.status == "active",
                Schedule.start_date <= request.end_date,
                (Schedule.end_date.is_(None))
                | (Schedule.end_date >= request.start_date),
            )
            .order_by(Schedule.id)
        ).all()

        now = utc_now()
        values: list[dict[str, object]] = []
        for schedule in schedules:
            first_day = max(request.start_date, schedule.start_date)
            last_day = min(
                request.end_date,
                schedule.end_date or request.end_date,
            )
            days_in_schedule_range = (last_day - first_day).days
            for offset in range(days_in_schedule_range + 1):
                occurrence_date = first_day + timedelta(days=offset)
                if _matching_weekday(schedule, occurrence_date):
                    local_occurrence = datetime.combine(
                        occurrence_date, schedule.scheduled_time
                    )
                    scheduled_at = local_datetime_to_utc(
                        local_occurrence, zone
                    )
                    values.append(
                        {
                            "schedule_id": schedule.id,
                            "medication_id": schedule.medication_id,
                            "scheduled_at": scheduled_at,
                            "status": "scheduled",
                            "actual_taken_at": None,
                            "notes": None,
                            "created_at": now,
                            "updated_at": now,
                        }
                    )

        if not values:
            db.commit()
            return 0

        statement = sqlite_insert(DoseEvent).values(values).on_conflict_do_nothing(
            index_elements=[DoseEvent.schedule_id, DoseEvent.scheduled_at]
        )
        result = db.execute(statement)
        created_count = result.rowcount or 0
        db.commit()
        return created_count
    except Exception:
        db.rollback()
        raise


def today_dose_events(db: Session) -> list[DoseEventResponse]:
    zone = get_profile_timezone(db)
    today = datetime.now(zone).date()
    start, end = local_date_range_to_utc(today, today, zone)
    statement = (
        _event_statement()
        .where(
            DoseEvent.scheduled_at >= start,
            DoseEvent.scheduled_at < end,
        )
        .order_by(DoseEvent.scheduled_at, DoseEvent.id)
    )
    return [_to_response(event, zone) for event in db.scalars(statement).all()]


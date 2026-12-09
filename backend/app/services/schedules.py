from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import DoseEvent, Medication, Schedule
from app.schemas.schedule import (
    ScheduleCreate,
    ScheduleResponse,
    ScheduleStatusUpdate,
    ScheduleUpdate,
    Weekday,
)
from app.services.errors import ConflictError, NotFoundError

_WEEKDAY_BITS = {
    Weekday.MONDAY: 0,
    Weekday.TUESDAY: 1,
    Weekday.WEDNESDAY: 2,
    Weekday.THURSDAY: 3,
    Weekday.FRIDAY: 4,
    Weekday.SATURDAY: 5,
    Weekday.SUNDAY: 6,
}


def _weekdays_to_mask(days: list[Weekday]) -> int:
    return sum(1 << _WEEKDAY_BITS[day] for day in days)


def _mask_to_weekdays(mask: int) -> list[Weekday]:
    return [
        day
        for day, bit in _WEEKDAY_BITS.items()
        if mask & (1 << bit)
    ]


def _to_response(schedule: Schedule) -> ScheduleResponse:
    return ScheduleResponse(
        id=schedule.id,
        medication_id=schedule.medication_id,
        scheduled_time=schedule.scheduled_time,
        dose_quantity=schedule.dose_quantity,
        dose_unit=schedule.dose_unit,
        recurrence_days=_mask_to_weekdays(schedule.days_of_week),
        start_date=schedule.start_date,
        end_date=schedule.end_date,
        is_active=schedule.is_active,
        created_at=schedule.created_at,
        updated_at=schedule.updated_at,
    )


def _get_schedule(db: Session, schedule_id: int) -> Schedule:
    schedule = db.get(Schedule, schedule_id)
    if schedule is None:
        raise NotFoundError("Schedule not found")
    return schedule


def list_schedules(db: Session, medication_id: int) -> list[ScheduleResponse]:
    if db.get(Medication, medication_id) is None:
        raise NotFoundError("Medication not found")
    schedules = db.scalars(
        select(Schedule)
        .where(Schedule.medication_id == medication_id)
        .order_by(Schedule.id)
    ).all()
    return [_to_response(schedule) for schedule in schedules]


def create_schedule(
    db: Session, medication_id: int, values: ScheduleCreate
) -> ScheduleResponse:
    medication = db.get(Medication, medication_id)
    if medication is None:
        raise NotFoundError("Medication not found")
    if medication.status in {"completed", "discontinued"}:
        raise ConflictError(
            "Schedules cannot be created for completed or discontinued medications"
        )

    fields = values.model_dump(exclude={"recurrence_days"})
    schedule = Schedule(
        medication_id=medication_id,
        days_of_week=_weekdays_to_mask(values.recurrence_days),
        **fields,
    )
    db.add(schedule)
    db.commit()
    db.refresh(schedule)
    return _to_response(schedule)


def get_schedule(db: Session, schedule_id: int) -> ScheduleResponse:
    return _to_response(_get_schedule(db, schedule_id))


def update_schedule(
    db: Session, schedule_id: int, values: ScheduleUpdate
) -> ScheduleResponse:
    schedule = _get_schedule(db, schedule_id)
    fields = values.model_dump(exclude={"recurrence_days"})
    for field, value in fields.items():
        setattr(schedule, field, value)
    schedule.days_of_week = _weekdays_to_mask(values.recurrence_days)
    schedule.updated_at = utc_now()
    db.commit()
    db.refresh(schedule)
    return _to_response(schedule)


def update_schedule_status(
    db: Session, schedule_id: int, values: ScheduleStatusUpdate
) -> ScheduleResponse:
    schedule = _get_schedule(db, schedule_id)
    medication = db.get(Medication, schedule.medication_id)
    if medication is None:
        raise NotFoundError("Medication not found")
    if values.is_active and medication.status in {"completed", "discontinued"}:
        raise ConflictError(
            "Schedules cannot be activated for completed or discontinued medications"
        )
    schedule.is_active = values.is_active
    schedule.updated_at = utc_now()
    db.commit()
    db.refresh(schedule)
    return _to_response(schedule)


def delete_schedule(db: Session, schedule_id: int) -> None:
    schedule = _get_schedule(db, schedule_id)
    has_history = db.scalar(
        select(DoseEvent.id)
        .where(DoseEvent.schedule_id == schedule_id)
        .limit(1)
    )
    if has_history is not None:
        schedule.is_active = False
        schedule.updated_at = utc_now()
    else:
        db.delete(schedule)
    db.commit()

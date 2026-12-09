from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.schedule import (
    ScheduleCreate,
    ScheduleResponse,
    ScheduleStatusUpdate,
    ScheduleUpdate,
)
from app.services.schedules import (
    create_schedule,
    delete_schedule,
    get_schedule,
    list_schedules,
    update_schedule,
    update_schedule_status,
)

router = APIRouter(tags=["schedules"])


@router.get(
    "/medications/{medication_id}/schedules",
    response_model=list[ScheduleResponse],
)
def read_schedules(
    medication_id: int,
    db: Session = Depends(get_db),
) -> list[ScheduleResponse]:
    return list_schedules(db, medication_id)


@router.post(
    "/medications/{medication_id}/schedules",
    response_model=ScheduleResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_schedule(
    medication_id: int,
    values: ScheduleCreate,
    db: Session = Depends(get_db),
) -> ScheduleResponse:
    return create_schedule(db, medication_id, values)


@router.get("/schedules/{schedule_id}", response_model=ScheduleResponse)
def read_schedule(
    schedule_id: int,
    db: Session = Depends(get_db),
) -> ScheduleResponse:
    return get_schedule(db, schedule_id)


@router.put("/schedules/{schedule_id}", response_model=ScheduleResponse)
def change_schedule(
    schedule_id: int,
    values: ScheduleUpdate,
    db: Session = Depends(get_db),
) -> ScheduleResponse:
    return update_schedule(db, schedule_id, values)


@router.patch(
    "/schedules/{schedule_id}/status",
    response_model=ScheduleResponse,
)
def change_schedule_status(
    schedule_id: int,
    values: ScheduleStatusUpdate,
    db: Session = Depends(get_db),
) -> ScheduleResponse:
    return update_schedule_status(db, schedule_id, values)


@router.delete(
    "/schedules/{schedule_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
def remove_schedule(
    schedule_id: int, db: Session = Depends(get_db)
) -> Response:
    delete_schedule(db, schedule_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

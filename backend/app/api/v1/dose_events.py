from datetime import date

from fastapi import APIRouter, Depends, Query
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.dose_event import (
    DoseEventResponse,
    DoseEventStatus,
    DoseEventStatusUpdate,
    DoseGenerationRequest,
    DoseGenerationResponse,
)
from app.services.dose_events import (
    generate_dose_events,
    get_dose_event,
    list_dose_events,
    today_dose_events,
    update_dose_event_status,
)

router = APIRouter(prefix="/dose-events", tags=["dose events"])


@router.post("/generate", response_model=DoseGenerationResponse)
def generate_events(
    request: DoseGenerationRequest,
    db: Session = Depends(get_db),
) -> DoseGenerationResponse:
    return DoseGenerationResponse(
        created_count=generate_dose_events(db, request)
    )


@router.get("/today", response_model=list[DoseEventResponse])
def read_today_events(
    db: Session = Depends(get_db),
) -> list[DoseEventResponse]:
    return today_dose_events(db)


@router.get("", response_model=list[DoseEventResponse])
def read_dose_events(
    on_date: date | None = Query(default=None, alias="date"),
    start_date: date | None = None,
    end_date: date | None = None,
    status_filter: DoseEventStatus | None = Query(default=None, alias="status"),
    medication_id: int | None = Query(default=None, gt=0),
    db: Session = Depends(get_db),
) -> list[DoseEventResponse]:
    return list_dose_events(
        db,
        on_date=on_date,
        start_date=start_date,
        end_date=end_date,
        status=status_filter,
        medication_id=medication_id,
    )


@router.get("/{event_id}", response_model=DoseEventResponse)
def read_dose_event(
    event_id: int,
    db: Session = Depends(get_db),
) -> DoseEventResponse:
    return get_dose_event(db, event_id)


@router.patch("/{event_id}/status", response_model=DoseEventResponse)
def change_dose_event_status(
    event_id: int,
    values: DoseEventStatusUpdate,
    db: Session = Depends(get_db),
) -> DoseEventResponse:
    return update_dose_event_status(db, event_id, values)

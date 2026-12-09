from datetime import date, datetime, time, timezone
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

DoseEventStatus = Literal["scheduled", "taken", "skipped", "missed"]
MAX_GENERATION_DAYS = 366


class DoseGenerationRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    start_date: date
    end_date: date

    @model_validator(mode="after")
    def end_date_must_not_precede_start_date(self) -> "DoseGenerationRequest":
        if self.end_date < self.start_date:
            raise ValueError("End date cannot be earlier than start date")
        if (self.end_date - self.start_date).days + 1 > MAX_GENERATION_DAYS:
            raise ValueError(
                f"Generation range cannot exceed {MAX_GENERATION_DAYS} days"
            )
        return self


class DoseEventStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: DoseEventStatus
    actual_taken_at: datetime | None = None

    @field_validator("actual_taken_at")
    @classmethod
    def actual_taken_at_must_be_aware_and_not_future(
        cls, value: datetime | None
    ) -> datetime | None:
        if value is None:
            return None
        if value.tzinfo is None or value.utcoffset() is None:
            raise ValueError("Actual taken time must include a timezone")
        if value.astimezone(timezone.utc) > datetime.now(timezone.utc):
            raise ValueError("Actual taken time cannot be in the future")
        return value

    @model_validator(mode="after")
    def actual_time_only_for_taken_status(self) -> "DoseEventStatusUpdate":
        if self.status != "taken" and self.actual_taken_at is not None:
            raise ValueError("Actual taken time is only valid for taken doses")
        return self


class DoseEventResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    schedule_id: int
    medication_id: int
    medicine_name: str
    scheduled_at: datetime
    scheduled_time: time
    timezone: str
    dose_quantity: Decimal
    dose_unit: str
    status: DoseEventStatus
    actual_taken_at: datetime | None
    notes: str | None
    created_at: datetime
    updated_at: datetime


class DoseGenerationResponse(BaseModel):
    created_count: int = Field(ge=0)

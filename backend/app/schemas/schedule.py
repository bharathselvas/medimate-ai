from datetime import date, datetime, time
from decimal import Decimal
from enum import Enum

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class Weekday(str, Enum):
    MONDAY = "monday"
    TUESDAY = "tuesday"
    WEDNESDAY = "wednesday"
    THURSDAY = "thursday"
    FRIDAY = "friday"
    SATURDAY = "saturday"
    SUNDAY = "sunday"


class ScheduleFields(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    scheduled_time: time
    dose_quantity: Decimal = Field(
        gt=0, max_digits=10, decimal_places=3
    )
    dose_unit: str = Field(min_length=1, max_length=50)
    recurrence_days: list[Weekday] = Field(
        default_factory=lambda: list(Weekday), min_length=1, max_length=7
    )
    start_date: date
    end_date: date | None = None

    @field_validator("scheduled_time")
    @classmethod
    def scheduled_time_must_be_local_wall_time(cls, value: time) -> time:
        if value.tzinfo is not None and value.utcoffset() is not None:
            raise ValueError("Scheduled time must not contain a timezone offset")
        return value

    @field_validator("dose_unit")
    @classmethod
    def dose_unit_must_not_be_blank(cls, value: str) -> str:
        if not value:
            raise ValueError("Dose unit must not be blank")
        return value

    @field_validator("recurrence_days")
    @classmethod
    def recurrence_days_must_be_unique(
        cls, value: list[Weekday]
    ) -> list[Weekday]:
        if len(set(value)) != len(value):
            raise ValueError("Recurrence days must not contain duplicates")
        return value

    @model_validator(mode="after")
    def end_date_must_not_precede_start_date(self) -> "ScheduleFields":
        if self.end_date is not None and self.end_date < self.start_date:
            raise ValueError("End date cannot be earlier than start date")
        return self


class ScheduleCreate(ScheduleFields):
    is_active: bool = True


class ScheduleUpdate(ScheduleFields):
    pass


class ScheduleStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    is_active: bool


class ScheduleResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    medication_id: int
    scheduled_time: time
    dose_quantity: Decimal
    dose_unit: str
    recurrence_days: list[Weekday]
    start_date: date
    end_date: date | None
    is_active: bool
    created_at: datetime
    updated_at: datetime

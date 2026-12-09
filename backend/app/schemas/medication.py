from datetime import date, datetime
from decimal import Decimal
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

MedicationStatus = Literal["active", "paused", "completed", "discontinued"]
MedicationRoute = Literal["oral", "topical", "inhalation", "injection", "other"]


class MedicationFields(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    medicine_name: str = Field(min_length=1, max_length=200)
    generic_name: str | None = Field(default=None, max_length=200)
    active_ingredients: list[dict[str, Any]] | None = Field(
        default=None, max_length=100
    )
    strength: str | None = Field(default=None, max_length=100)
    dosage: Decimal | None = Field(
        default=None, gt=0, max_digits=10, decimal_places=3
    )
    dosage_unit: str | None = Field(default=None, max_length=50)
    route: MedicationRoute | None = None
    frequency: str | None = Field(default=None, max_length=200)
    instructions: str = Field(default="", max_length=5000)
    start_date: date | None = None
    end_date: date | None = None

    @field_validator(
        "generic_name", "strength", "dosage_unit", "frequency"
    )
    @classmethod
    def optional_text_must_not_be_blank(cls, value: str | None) -> str | None:
        if value is not None and not value:
            raise ValueError("Value must not be blank")
        return value

    @field_validator("route", mode="before")
    @classmethod
    def normalize_route(cls, value: Any) -> Any:
        return value.strip().lower() if isinstance(value, str) else value

    @model_validator(mode="after")
    def end_date_must_not_precede_start_date(self) -> "MedicationFields":
        if (
            self.start_date is not None
            and self.end_date is not None
            and self.end_date < self.start_date
        ):
            raise ValueError("End date cannot be earlier than start date")
        return self


class MedicationCreate(MedicationFields):
    status: MedicationStatus = "active"


class MedicationUpdate(MedicationFields):
    pass


class MedicationStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: MedicationStatus


class MedicationResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    medicine_name: str
    generic_name: str | None
    active_ingredients: list[dict[str, Any]] | None
    strength: str | None
    dosage: Decimal | None
    dosage_unit: str | None
    route: MedicationRoute | None
    frequency: str | None
    instructions: str
    start_date: date | None
    end_date: date | None
    status: MedicationStatus
    created_at: datetime
    updated_at: datetime
    discontinued_at: datetime | None

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

AllergySeverity = Literal["mild", "moderate", "severe", "unknown"]


class AllergyWrite(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    name: str = Field(min_length=1, max_length=200)
    reaction: str | None = Field(default=None, max_length=500)
    severity: AllergySeverity | None = None
    notes: str | None = Field(default=None, max_length=5000)

    @field_validator("reaction", "notes")
    @classmethod
    def optional_text_must_not_be_blank(cls, value: str | None) -> str | None:
        if value is not None and not value:
            raise ValueError("Value must not be blank")
        return value


class AllergyResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    reaction: str | None
    severity: AllergySeverity | None
    notes: str | None
    created_at: datetime
    updated_at: datetime

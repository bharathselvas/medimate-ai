from datetime import date, datetime

from pydantic import BaseModel, ConfigDict, Field, field_validator


class ConditionWrite(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    name: str = Field(min_length=1, max_length=200)
    notes: str | None = Field(default=None, max_length=5000)
    diagnosed_date: date | None = None

    @field_validator("notes")
    @classmethod
    def optional_notes_must_not_be_blank(cls, value: str | None) -> str | None:
        if value is not None and not value:
            raise ValueError("Notes must not be blank")
        return value

    @field_validator("diagnosed_date")
    @classmethod
    def diagnosed_date_must_not_be_in_future(
        cls, value: date | None
    ) -> date | None:
        if value is not None and value > date.today():
            raise ValueError("Diagnosed date cannot be in the future")
        return value


class ConditionResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    notes: str | None
    diagnosed_date: date | None
    created_at: datetime
    updated_at: datetime

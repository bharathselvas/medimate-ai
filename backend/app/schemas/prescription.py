from datetime import date, datetime
from typing import Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    field_validator,
    model_validator,
)

from app.schemas.medication import MedicationRoute

MetadataAmbiguousField = Literal[
    "doctor_name", "prescription_date", "healthcare_facility"
]
MedicineAmbiguousField = Literal[
    "medicine_name",
    "generic_name",
    "active_ingredients",
    "strength",
    "dosage",
    "dosage_unit",
    "route",
    "frequency",
    "duration_days",
    "instructions",
]
VerificationStatus = Literal["needs_review", "verified", "rejected"]


class ActiveIngredient(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    name: str = Field(min_length=1, max_length=200)
    amount: str | None = Field(default=None, max_length=100)


class PrescriptionMedicineExtraction(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    medicine_name: str | None = Field(default=None, max_length=200)
    generic_name: str | None = Field(default=None, max_length=200)
    active_ingredients: list[ActiveIngredient] | None = Field(
        default=None, max_length=20
    )
    strength: str | None = Field(default=None, max_length=100)
    dosage: str | None = Field(default=None, max_length=200)
    dosage_unit: str | None = Field(default=None, max_length=100)
    route: MedicationRoute | None = None
    frequency: str | None = Field(default=None, max_length=200)
    duration_days: int | None = Field(default=None, ge=1, le=3650)
    instructions: str | None = Field(default=None, max_length=5000)
    extraction_confidence: float | None = Field(default=None, ge=0, le=1)
    ambiguous_fields: list[MedicineAmbiguousField] = Field(
        default_factory=list, max_length=10
    )

    @field_validator(
        "medicine_name",
        "generic_name",
        "strength",
        "dosage",
        "dosage_unit",
        "frequency",
        "instructions",
    )
    @classmethod
    def blank_text_becomes_none(cls, value: str | None) -> str | None:
        return value or None

    @model_validator(mode="after")
    def clear_ambiguous_values(self) -> "PrescriptionMedicineExtraction":
        for field in self.ambiguous_fields:
            setattr(self, field, None)
        return self


class PrescriptionExtraction(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    raw_text: str = Field(default="", max_length=20000)
    doctor_name: str | None = Field(default=None, max_length=200)
    prescription_date: date | None = None
    healthcare_facility: str | None = Field(default=None, max_length=200)
    ambiguous_fields: list[MetadataAmbiguousField] = Field(
        default_factory=list, max_length=3
    )
    medicines: list[PrescriptionMedicineExtraction] = Field(
        default_factory=list, max_length=100
    )

    @field_validator("doctor_name", "healthcare_facility")
    @classmethod
    def blank_metadata_becomes_none(cls, value: str | None) -> str | None:
        return value or None

    @model_validator(mode="after")
    def clear_ambiguous_metadata(self) -> "PrescriptionExtraction":
        for field in self.ambiguous_fields:
            setattr(self, field, None)
        return self


class PrescriptionItemReview(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    medicine_name: str | None = Field(default=None, max_length=200)
    generic_name: str | None = Field(default=None, max_length=200)
    active_ingredients: list[ActiveIngredient] | None = Field(
        default=None, max_length=20
    )
    strength: str | None = Field(default=None, max_length=100)
    dosage: str | None = Field(default=None, max_length=200)
    dosage_unit: str | None = Field(default=None, max_length=100)
    route: MedicationRoute | None = None
    frequency: str | None = Field(default=None, max_length=200)
    duration_days: int | None = Field(default=None, ge=1, le=3650)
    instructions: str | None = Field(default=None, max_length=5000)
    ambiguous_fields: list[MedicineAmbiguousField] | None = Field(
        default=None, max_length=10
    )
    verification_status: VerificationStatus

    @field_validator(
        "medicine_name",
        "generic_name",
        "strength",
        "dosage",
        "dosage_unit",
        "frequency",
        "instructions",
    )
    @classmethod
    def blank_text_becomes_none(cls, value: str | None) -> str | None:
        return value or None

class PrescriptionListItem(BaseModel):
    id: int
    original_filename: str
    status: Literal["pending_review", "confirmed", "rejected"]
    extraction_status: Literal["not_started", "pending", "completed", "failed"]
    uploaded_at: datetime
    processed_at: datetime | None
    item_count: int


class PrescriptionUploadResponse(BaseModel):
    id: int
    original_filename: str
    status: Literal["pending_review", "confirmed", "rejected"]
    extraction_status: Literal["not_started", "pending", "completed", "failed"]
    uploaded_at: datetime


class PrescriptionItemResponse(BaseModel):
    id: int
    prescription_id: int
    medicine_name: str | None
    generic_name: str | None
    active_ingredients: list[ActiveIngredient] | None
    strength: str | None
    dosage: str | None
    dosage_unit: str | None
    route: str | None
    frequency: str | None
    duration_days: int | None
    instructions: str | None
    ambiguous_fields: list[str]
    extraction_confidence: float | None
    verification_status: VerificationStatus
    user_corrected: bool
    medication_id: int | None
    created_at: datetime


class PrescriptionResponse(BaseModel):
    id: int
    original_filename: str
    status: Literal["pending_review", "confirmed", "rejected"]
    extraction_status: Literal["not_started", "pending", "completed", "failed"]
    extracted_text: str | None
    doctor_name: str | None
    prescription_date: date | None
    healthcare_facility: str | None
    ambiguous_fields: list[str]
    uploaded_at: datetime
    processed_at: datetime | None
    notes: str | None
    items: list[PrescriptionItemResponse]

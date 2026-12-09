from datetime import date, datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    CheckConstraint,
    Date,
    Float,
    ForeignKey,
    Index,
    Integer,
    JSON,
    String,
    Text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now

if TYPE_CHECKING:
    from app.models.medication import Medication


class Prescription(Base):
    __tablename__ = "prescriptions"
    __table_args__ = (
        CheckConstraint(
            "status IN ('pending_review', 'confirmed', 'rejected')",
            name="status",
        ),
        CheckConstraint(
            "extraction_status IN ('not_started', 'pending', 'completed', 'failed')",
            name="extraction_status",
        ),
        CheckConstraint("length(trim(original_image_path)) > 0", name="image_path"),
        CheckConstraint("length(trim(original_filename)) > 0", name="filename"),
        Index("ix_prescriptions_status_uploaded_at", "status", "uploaded_at"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    original_image_path: Mapped[str] = mapped_column(String(1000), nullable=False)
    original_filename: Mapped[str] = mapped_column(String(255), nullable=False)
    status: Mapped[str] = mapped_column(
        String(32), nullable=False, default="pending_review"
    )
    extracted_text: Mapped[str | None] = mapped_column(Text)
    doctor_name: Mapped[str | None] = mapped_column(String(200))
    prescription_date: Mapped[date | None] = mapped_column(Date)
    healthcare_facility: Mapped[str | None] = mapped_column(String(200))
    ambiguous_fields: Mapped[list[str] | None] = mapped_column(JSON)
    extraction_status: Mapped[str] = mapped_column(
        String(32), nullable=False, default="not_started"
    )
    uploaded_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    processed_at: Mapped[datetime | None] = mapped_column(UTCDateTime())
    notes: Mapped[str | None] = mapped_column(Text)

    items: Mapped[list["PrescriptionItem"]] = relationship(
        back_populates="prescription",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="PrescriptionItem.id",
    )
    extractions: Mapped[list["PrescriptionExtraction"]] = relationship(
        back_populates="prescription",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="PrescriptionExtraction.id",
    )


class PrescriptionItem(Base):
    __tablename__ = "prescription_items"
    __table_args__ = (
        CheckConstraint(
            "verification_status IN ('needs_review', 'verified', 'rejected')",
            name="verification_status",
        ),
        CheckConstraint(
            "duration_days IS NULL OR duration_days > 0",
            name="duration_days",
        ),
        CheckConstraint(
            "extraction_confidence IS NULL OR "
            "(extraction_confidence >= 0 AND extraction_confidence <= 1)",
            name="extraction_confidence",
        ),
        CheckConstraint("length(trim(medicine_name)) > 0", name="medicine_name"),
        Index("ix_prescription_items_prescription_id", "prescription_id"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    prescription_id: Mapped[int] = mapped_column(
        ForeignKey("prescriptions.id", ondelete="CASCADE"), nullable=False
    )
    medicine_name: Mapped[str | None] = mapped_column(String(200))
    generic_name: Mapped[str | None] = mapped_column(String(200))
    active_ingredients: Mapped[list[dict[str, str | None]] | None] = mapped_column(JSON)
    strength: Mapped[str | None] = mapped_column(String(100))
    dosage: Mapped[str | None] = mapped_column(String(200))
    dosage_unit: Mapped[str | None] = mapped_column(String(100))
    route: Mapped[str | None] = mapped_column(String(50))
    frequency: Mapped[str | None] = mapped_column(String(200))
    duration_days: Mapped[int | None] = mapped_column(Integer)
    instructions: Mapped[str | None] = mapped_column(Text)
    ambiguous_fields: Mapped[list[str] | None] = mapped_column(JSON)
    extraction_confidence: Mapped[float | None] = mapped_column(Float)
    verification_status: Mapped[str] = mapped_column(
        String(32), nullable=False, default="needs_review"
    )
    user_corrected: Mapped[bool] = mapped_column(nullable=False, default=False)
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )

    prescription: Mapped[Prescription] = relationship(back_populates="items")
    medication: Mapped["Medication | None"] = relationship(
        back_populates="prescription_item", uselist=False
    )


class PrescriptionExtraction(Base):
    __tablename__ = "prescription_extractions"
    __table_args__ = (
        CheckConstraint(
            "status IN ('pending', 'completed', 'failed')",
            name="status",
        ),
        Index(
            "ix_prescription_extractions_prescription_created",
            "prescription_id",
            "created_at",
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    prescription_id: Mapped[int] = mapped_column(
        ForeignKey("prescriptions.id", ondelete="CASCADE"), nullable=False
    )
    model_name: Mapped[str] = mapped_column(String(100), nullable=False)
    status: Mapped[str] = mapped_column(String(32), nullable=False)
    response_json: Mapped[dict[str, object] | None] = mapped_column(JSON)
    error_code: Mapped[str | None] = mapped_column(String(64))
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )

    prescription: Mapped[Prescription] = relationship(back_populates="extractions")

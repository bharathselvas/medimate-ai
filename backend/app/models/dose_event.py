from datetime import datetime
from typing import TYPE_CHECKING

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now

if TYPE_CHECKING:
    from app.models.medication import Medication
    from app.models.schedule import Schedule


class DoseEvent(Base):
    __tablename__ = "dose_events"
    __table_args__ = (
        CheckConstraint(
            "status IN ('scheduled', 'taken', 'skipped', 'missed')",
            name="status",
        ),
        CheckConstraint(
            "status != 'taken' OR actual_taken_at IS NOT NULL",
            name="taken_timestamp",
        ),
        ForeignKeyConstraint(
            ["schedule_id", "medication_id"],
            ["schedules.id", "schedules.medication_id"],
            ondelete="RESTRICT",
        ),
        UniqueConstraint(
            "schedule_id", "scheduled_at", name="uq_dose_events_occurrence"
        ),
        Index("ix_dose_events_medication_scheduled", "medication_id", "scheduled_at"),
        Index("ix_dose_events_status_scheduled", "status", "scheduled_at"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    schedule_id: Mapped[int] = mapped_column(Integer, nullable=False)
    medication_id: Mapped[int] = mapped_column(
        ForeignKey("medications.id", ondelete="RESTRICT"), nullable=False
    )
    scheduled_at: Mapped[datetime] = mapped_column(UTCDateTime(), nullable=False)
    actual_taken_at: Mapped[datetime | None] = mapped_column(UTCDateTime())
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="scheduled")
    notes: Mapped[str | None] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now, onupdate=utc_now
    )

    schedule: Mapped["Schedule"] = relationship(
        back_populates="dose_events", foreign_keys=[schedule_id]
    )
    medication: Mapped["Medication"] = relationship(
        back_populates="dose_events", foreign_keys=[medication_id]
    )

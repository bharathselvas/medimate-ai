from datetime import date, datetime, time
from decimal import Decimal
from typing import TYPE_CHECKING

from sqlalchemy import (
    CheckConstraint,
    Date,
    ForeignKey,
    Index,
    Integer,
    Numeric,
    String,
    Time,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now

if TYPE_CHECKING:
    from app.models.dose_event import DoseEvent
    from app.models.medication import Medication


class Schedule(Base):
    __tablename__ = "schedules"
    __table_args__ = (
        CheckConstraint("dose_quantity > 0", name="dose_quantity_positive"),
        CheckConstraint("days_of_week BETWEEN 1 AND 127", name="days_of_week"),
        CheckConstraint(
            "end_date IS NULL OR end_date >= start_date", name="date_range"
        ),
        CheckConstraint("length(trim(dose_unit)) > 0", name="dose_unit"),
        UniqueConstraint("id", "medication_id", name="uq_schedules_id_medication"),
        Index("ix_schedules_medication_active", "medication_id", "is_active"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    medication_id: Mapped[int] = mapped_column(
        ForeignKey("medications.id", ondelete="RESTRICT"), nullable=False
    )
    scheduled_time: Mapped[time] = mapped_column(Time, nullable=False)
    dose_quantity: Mapped[Decimal] = mapped_column(Numeric(10, 3), nullable=False)
    dose_unit: Mapped[str] = mapped_column(String(50), nullable=False)
    days_of_week: Mapped[int] = mapped_column(Integer, nullable=False, default=127)
    start_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date | None] = mapped_column(Date)
    is_active: Mapped[bool] = mapped_column(nullable=False, default=True)
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now, onupdate=utc_now
    )

    medication: Mapped["Medication"] = relationship(back_populates="schedules")
    dose_events: Mapped[list["DoseEvent"]] = relationship(
        back_populates="schedule",
        foreign_keys="DoseEvent.schedule_id",
        order_by="DoseEvent.scheduled_at",
    )

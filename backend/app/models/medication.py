from datetime import date, datetime
from decimal import Decimal
from typing import TYPE_CHECKING, Any

from sqlalchemy import (
    CheckConstraint,
    Date,
    ForeignKey,
    Index,
    JSON,
    Numeric,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.ext.hybrid import hybrid_property
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now

if TYPE_CHECKING:
    from app.models.dose_event import DoseEvent
    from app.models.prescription import PrescriptionItem
    from app.models.schedule import Schedule
    from app.models.stock_transaction import StockTransaction


class Medication(Base):
    __tablename__ = "medications"
    __table_args__ = (
        CheckConstraint(
            "status IN ('active', 'paused', 'completed', 'discontinued')",
            name="status",
        ),
        CheckConstraint("dosage > 0", name="dosage_positive"),
        CheckConstraint(
            "end_date IS NULL OR end_date >= start_date", name="date_range"
        ),
        CheckConstraint("length(trim(medicine_name)) > 0", name="medicine_name"),
        CheckConstraint("length(trim(strength)) > 0", name="strength"),
        CheckConstraint("length(trim(dosage_unit)) > 0", name="dosage_unit"),
        CheckConstraint("length(trim(frequency)) > 0", name="frequency"),
        CheckConstraint(
            "low_stock_threshold IS NULL OR low_stock_threshold >= 0",
            name="low_stock_threshold",
        ),
        CheckConstraint(
            "stock_unit IS NULL OR length(trim(stock_unit)) > 0",
            name="stock_unit",
        ),
        UniqueConstraint("prescription_item_id", name="uq_medications_source_item"),
        Index("ix_medications_status", "status"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    prescription_item_id: Mapped[int | None] = mapped_column(
        ForeignKey("prescription_items.id", ondelete="SET NULL")
    )
    medicine_name: Mapped[str] = mapped_column(String(200), nullable=False)
    generic_name: Mapped[str | None] = mapped_column(String(200))
    active_ingredients: Mapped[list[dict[str, Any]] | None] = mapped_column(JSON)
    strength: Mapped[str | None] = mapped_column(String(100))
    dosage: Mapped[Decimal | None] = mapped_column(Numeric(10, 3))
    dosage_unit: Mapped[str | None] = mapped_column(String(50))
    route: Mapped[str | None] = mapped_column(String(50))
    frequency: Mapped[str | None] = mapped_column(String(200))
    instructions: Mapped[str] = mapped_column(Text, nullable=False, default="")
    start_date: Mapped[date | None] = mapped_column(Date)
    end_date: Mapped[date | None] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(32), nullable=False, default="active")
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now, onupdate=utc_now
    )
    discontinued_at: Mapped[datetime | None] = mapped_column(UTCDateTime())
    stock_unit: Mapped[str | None] = mapped_column(String(50))
    low_stock_threshold: Mapped[Decimal | None] = mapped_column(Numeric(12, 3))

    prescription_item: Mapped["PrescriptionItem | None"] = relationship(
        back_populates="medication"
    )
    schedules: Mapped[list["Schedule"]] = relationship(
        back_populates="medication", order_by="Schedule.scheduled_time"
    )
    dose_events: Mapped[list["DoseEvent"]] = relationship(
        back_populates="medication", order_by="DoseEvent.scheduled_at"
    )
    stock_transactions: Mapped[list["StockTransaction"]] = relationship(
        back_populates="medication", order_by="StockTransaction.created_at"
    )

    @hybrid_property
    def stock_on_hand(self) -> Decimal:
        total = Decimal("0")
        for transaction in self.stock_transactions:
            if transaction.transaction_type == "dose_deduction":
                total -= transaction.quantity
            else:
                total += transaction.quantity
        return total

    @stock_on_hand.inplace.expression
    @classmethod
    def _stock_on_hand_expression(cls):
        from sqlalchemy import case, func, select

        from app.models.stock_transaction import StockTransaction

        signed_quantity = case(
            (
                StockTransaction.transaction_type == "dose_deduction",
                -StockTransaction.quantity,
            ),
            else_=StockTransaction.quantity,
        )
        return (
            select(func.coalesce(func.sum(signed_quantity), 0))
            .where(StockTransaction.medication_id == cls.id)
            .scalar_subquery()
        )

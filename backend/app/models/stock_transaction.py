from datetime import datetime
from decimal import Decimal
from typing import TYPE_CHECKING

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    Index,
    Numeric,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now

if TYPE_CHECKING:
    from app.models.dose_event import DoseEvent
    from app.models.medication import Medication


class StockTransaction(Base):
    __tablename__ = "stock_transactions"
    __table_args__ = (
        CheckConstraint(
            "transaction_type IN "
            "('initial', 'addition', 'dose_deduction', 'adjustment', "
            "'dose_reversal')",
            name="transaction_type",
        ),
        CheckConstraint(
            "(transaction_type = 'adjustment' AND quantity != 0) OR "
            "(transaction_type != 'adjustment' AND quantity > 0)",
            name="quantity",
        ),
        CheckConstraint(
            "transaction_type != 'dose_reversal' OR reversal_of_id IS NOT NULL",
            name="dose_reversal_reference",
        ),
        CheckConstraint(
            "reversal_of_id IS NULL OR transaction_type = 'dose_reversal'",
            name="reversal_transaction_type",
        ),
        UniqueConstraint("reversal_of_id", name="uq_stock_reversal_of"),
        Index(
            "ix_stock_transactions_medication_created", "medication_id", "created_at"
        ),
        Index("ix_stock_transactions_dose_event", "dose_event_id"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    medication_id: Mapped[int] = mapped_column(
        ForeignKey("medications.id", ondelete="RESTRICT"), nullable=False
    )
    transaction_type: Mapped[str] = mapped_column(String(32), nullable=False)
    quantity: Mapped[Decimal] = mapped_column(Numeric(12, 3), nullable=False)
    reason: Mapped[str | None] = mapped_column(Text)
    dose_event_id: Mapped[int | None] = mapped_column(
        ForeignKey("dose_events.id", ondelete="RESTRICT")
    )
    reversal_of_id: Mapped[int | None] = mapped_column(
        ForeignKey("stock_transactions.id", ondelete="RESTRICT")
    )
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )

    medication: Mapped["Medication"] = relationship(back_populates="stock_transactions")
    dose_event: Mapped["DoseEvent | None"] = relationship()
    reversal_of: Mapped["StockTransaction | None"] = relationship(
        remote_side="StockTransaction.id", foreign_keys=[reversal_of_id]
    )

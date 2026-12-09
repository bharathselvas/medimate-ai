from datetime import date, datetime
from decimal import Decimal
from typing import Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    field_validator,
    model_validator,
)

StockStatus = Literal["sufficient", "low", "out_of_stock", "unknown"]
StockTransactionInputType = Literal["initial_stock", "addition", "adjustment"]
StockTransactionResponseType = Literal[
    "initial_stock", "addition", "dose_deduction", "adjustment", "dose_reversal"
]


class StockSettingsUpdate(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    quantity_unit: str = Field(min_length=1, max_length=50)
    low_stock_threshold: Decimal | None = Field(
        ge=0, max_digits=12, decimal_places=3
    )

    @field_validator("quantity_unit")
    @classmethod
    def quantity_unit_must_not_be_blank(cls, value: str) -> str:
        if not value:
            raise ValueError("Quantity unit must not be blank")
        return value


class StockTransactionCreate(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")

    transaction_type: StockTransactionInputType
    quantity: Decimal = Field(max_digits=12, decimal_places=3)
    quantity_unit: str = Field(min_length=1, max_length=50)
    reason: str | None = Field(default=None, max_length=1000)

    @field_validator("quantity_unit")
    @classmethod
    def quantity_unit_must_not_be_blank(cls, value: str) -> str:
        if not value:
            raise ValueError("Quantity unit must not be blank")
        return value

    @field_validator("reason")
    @classmethod
    def blank_reason_becomes_none(cls, value: str | None) -> str | None:
        return value or None

    @model_validator(mode="after")
    def validate_quantity_sign(self) -> "StockTransactionCreate":
        if self.transaction_type in {"initial_stock", "addition"}:
            if self.quantity <= 0:
                raise ValueError("Initial stock and additions must be positive")
        elif self.quantity == 0:
            raise ValueError("Adjustment quantity cannot be zero")
        return self


class StockTransactionResponse(BaseModel):
    id: int
    medication_id: int
    transaction_type: StockTransactionResponseType
    quantity: Decimal
    quantity_unit: str | None
    reason: str | None
    dose_event_id: int | None
    reversal_of_id: int | None
    created_at: datetime


class StockResponse(BaseModel):
    medication_id: int
    medicine_name: str
    current_quantity: Decimal | None
    quantity_unit: str | None
    low_stock_threshold: Decimal | None
    estimated_days_remaining: Decimal | None
    estimated_run_out_date: date | None
    stock_status: StockStatus


class LowStockMedicationResponse(StockResponse):
    pass

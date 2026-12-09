from fastapi import APIRouter, Depends, status
from sqlalchemy.orm import Session

from app.database.session import get_db
from app.schemas.stock import (
    StockResponse,
    StockSettingsUpdate,
    StockTransactionCreate,
    StockTransactionResponse,
)
from app.services.stock import (
    create_stock_transaction,
    get_stock,
    list_low_stock,
    list_stock_transactions,
    update_stock_settings,
)

router = APIRouter(tags=["stock"])


@router.get(
    "/medications/{medication_id}/stock",
    response_model=StockResponse,
)
def read_stock(
    medication_id: int,
    db: Session = Depends(get_db),
) -> StockResponse:
    return get_stock(db, medication_id)


@router.put(
    "/medications/{medication_id}/stock/settings",
    response_model=StockResponse,
)
def change_stock_settings(
    medication_id: int,
    values: StockSettingsUpdate,
    db: Session = Depends(get_db),
) -> StockResponse:
    return update_stock_settings(db, medication_id, values)


@router.get(
    "/medications/{medication_id}/stock/transactions",
    response_model=list[StockTransactionResponse],
)
def read_stock_transactions(
    medication_id: int,
    db: Session = Depends(get_db),
) -> list[StockTransactionResponse]:
    return list_stock_transactions(db, medication_id)


@router.post(
    "/medications/{medication_id}/stock/transactions",
    response_model=StockTransactionResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_stock_transaction(
    medication_id: int,
    values: StockTransactionCreate,
    db: Session = Depends(get_db),
) -> StockTransactionResponse:
    return create_stock_transaction(db, medication_id, values)


@router.get("/stock/low", response_model=list[StockResponse])
def read_low_stock(
    db: Session = Depends(get_db),
) -> list[StockResponse]:
    return list_low_stock(db)

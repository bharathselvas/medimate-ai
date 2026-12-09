from datetime import date, datetime, timedelta
from decimal import Decimal, ROUND_CEILING, ROUND_HALF_UP
from zoneinfo import ZoneInfo

from sqlalchemy import case, func, select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import DoseEvent, Medication, Schedule, StockTransaction
from app.schemas.stock import (
    StockResponse,
    StockSettingsUpdate,
    StockTransactionCreate,
    StockTransactionResponse,
)
from app.services.errors import ConflictError, NotFoundError
from app.services.timezones import get_profile_timezone

_ONE_THOUSANDTH = Decimal("0.001")
_SEVEN = Decimal("7")


def begin_stock_write(db: Session) -> None:
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")


def _medication(db: Session, medication_id: int) -> Medication:
    medication = db.get(Medication, medication_id)
    if medication is None:
        raise NotFoundError("Medication not found")
    return medication


def _signed_quantity():
    return case(
        (
            StockTransaction.transaction_type == "dose_deduction",
            -StockTransaction.quantity,
        ),
        else_=StockTransaction.quantity,
    )


def _balance_and_count(db: Session, medication_id: int) -> tuple[Decimal, int]:
    count, balance = db.execute(
        select(func.count(StockTransaction.id), func.sum(_signed_quantity()))
        .where(StockTransaction.medication_id == medication_id)
    ).one()
    return count, Decimal(balance or 0)


def _transaction_response(
    transaction: StockTransaction, quantity_unit: str | None
) -> StockTransactionResponse:
    transaction_type = (
        "initial_stock"
        if transaction.transaction_type == "initial"
        else transaction.transaction_type
    )
    return StockTransactionResponse(
        id=transaction.id,
        medication_id=transaction.medication_id,
        transaction_type=transaction_type,
        quantity=transaction.quantity,
        quantity_unit=quantity_unit,
        reason=transaction.reason,
        dose_event_id=transaction.dose_event_id,
        reversal_of_id=transaction.reversal_of_id,
        created_at=transaction.created_at,
    )


def _estimate_consumption(
    medication: Medication,
    schedules: list[Schedule],
    current_quantity: Decimal | None,
    zone: ZoneInfo,
) -> tuple[Decimal | None, date | None]:
    if (
        current_quantity is None
        or medication.status != "active"
        or medication.stock_unit is None
    ):
        return None, None

    today = datetime.now(zone).date()
    active_schedules = [
        schedule
        for schedule in schedules
        if schedule.is_active
        and schedule.start_date <= today
        and (schedule.end_date is None or schedule.end_date >= today)
    ]
    if not active_schedules:
        return None, None

    daily_consumption = Decimal("0")
    stock_unit = medication.stock_unit.casefold()
    for schedule in active_schedules:
        if schedule.dose_unit.casefold() != stock_unit:
            return None, None
        doses_per_week = schedule.days_of_week.bit_count()
        if doses_per_week == 0:
            return None, None
        daily_consumption += (
            schedule.dose_quantity * Decimal(doses_per_week) / _SEVEN
        )

    if daily_consumption <= 0:
        return None, None

    unrounded_days = current_quantity / daily_consumption
    days_remaining = unrounded_days.quantize(
        _ONE_THOUSANDTH, rounding=ROUND_HALF_UP
    )
    days_to_run_out = int(
        unrounded_days.to_integral_value(rounding=ROUND_CEILING)
    )
    return days_remaining, today + timedelta(days=days_to_run_out)


def _stock_status(
    transaction_count: int,
    current_quantity: Decimal,
    low_stock_threshold: Decimal | None,
) -> str:
    if transaction_count == 0:
        return "unknown"
    if current_quantity <= 0:
        return "out_of_stock"
    if (
        low_stock_threshold is not None
        and current_quantity <= low_stock_threshold
    ):
        return "low"
    return "sufficient"


def _stock_response(
    medication: Medication,
    transaction_count: int,
    current_quantity: Decimal,
    schedules: list[Schedule],
    zone: ZoneInfo,
) -> StockResponse:
    known_quantity = current_quantity if transaction_count else None
    days_remaining, run_out_date = _estimate_consumption(
        medication, schedules, known_quantity, zone
    )
    return StockResponse(
        medication_id=medication.id,
        medicine_name=medication.medicine_name,
        current_quantity=known_quantity,
        quantity_unit=medication.stock_unit,
        low_stock_threshold=medication.low_stock_threshold,
        estimated_days_remaining=days_remaining,
        estimated_run_out_date=run_out_date,
        stock_status=_stock_status(
            transaction_count,
            current_quantity,
            medication.low_stock_threshold,
        ),
    )


def get_stock(db: Session, medication_id: int) -> StockResponse:
    medication = _medication(db, medication_id)
    transaction_count, current_quantity = _balance_and_count(
        db, medication_id
    )
    schedules = db.scalars(
        select(Schedule).where(Schedule.medication_id == medication_id)
    ).all()
    return _stock_response(
        medication,
        transaction_count,
        current_quantity,
        schedules,
        get_profile_timezone(db),
    )


def list_stock_transactions(
    db: Session, medication_id: int
) -> list[StockTransactionResponse]:
    medication = _medication(db, medication_id)
    transactions = db.scalars(
        select(StockTransaction)
        .where(StockTransaction.medication_id == medication_id)
        .order_by(StockTransaction.created_at, StockTransaction.id)
    ).all()
    return [
        _transaction_response(transaction, medication.stock_unit)
        for transaction in transactions
    ]


def update_stock_settings(
    db: Session,
    medication_id: int,
    values: StockSettingsUpdate,
) -> StockResponse:
    begin_stock_write(db)
    try:
        medication = _medication(db, medication_id)
        transaction_count, _ = _balance_and_count(db, medication_id)
        unit = values.quantity_unit.strip()
        if (
            transaction_count
            and medication.stock_unit is not None
            and medication.stock_unit.casefold() != unit.casefold()
        ):
            raise ConflictError(
                "The stock unit cannot change after transactions are recorded"
            )
        medication.stock_unit = (
            medication.stock_unit
            if medication.stock_unit
            and medication.stock_unit.casefold() == unit.casefold()
            else unit
        )
        medication.low_stock_threshold = values.low_stock_threshold
        medication.updated_at = utc_now()
        db.commit()
        db.refresh(medication)
    except Exception:
        db.rollback()
        raise
    return get_stock(db, medication_id)


def create_stock_transaction(
    db: Session,
    medication_id: int,
    values: StockTransactionCreate,
) -> StockTransactionResponse:
    begin_stock_write(db)
    try:
        medication = _medication(db, medication_id)
        transaction_count, current_quantity = _balance_and_count(
            db, medication_id
        )
        unit = values.quantity_unit.strip()
        if (
            medication.stock_unit is not None
            and medication.stock_unit.casefold() != unit.casefold()
        ):
            raise ConflictError(
                "Transaction quantity unit must match the medication stock unit"
            )
        if (
            values.transaction_type == "initial_stock"
            and transaction_count > 0
        ):
            raise ConflictError(
                "Initial stock can only be recorded before other stock transactions"
            )

        quantity = values.quantity
        new_balance = current_quantity + quantity
        if new_balance < 0:
            raise ConflictError("Stock transaction would make stock negative")

        if medication.stock_unit is None:
            medication.stock_unit = unit
        transaction = StockTransaction(
            medication_id=medication_id,
            transaction_type=(
                "initial"
                if values.transaction_type == "initial_stock"
                else values.transaction_type
            ),
            quantity=quantity,
            reason=values.reason,
        )
        db.add(transaction)
        db.commit()
        db.refresh(transaction)
    except Exception:
        db.rollback()
        raise
    return _transaction_response(transaction, medication.stock_unit)


def list_low_stock(db: Session) -> list[StockResponse]:
    zone = get_profile_timezone(db)
    statement = (
        select(
            Medication,
            func.count(StockTransaction.id),
            func.sum(_signed_quantity()),
        )
        .outerjoin(
            StockTransaction,
            StockTransaction.medication_id == Medication.id,
        )
        .where(Medication.status.not_in(("completed", "discontinued")))
        .group_by(Medication.id)
        .order_by(Medication.id)
    )
    rows = db.execute(statement).all()
    medication_ids = [medication.id for medication, _, _ in rows]
    schedules_by_medication: dict[int, list[Schedule]] = {
        medication_id: [] for medication_id in medication_ids
    }
    if medication_ids:
        schedules = db.scalars(
            select(Schedule).where(
                Schedule.medication_id.in_(medication_ids),
                Schedule.is_active.is_(True),
            )
        ).all()
        for schedule in schedules:
            schedules_by_medication[schedule.medication_id].append(schedule)

    low_stock: list[StockResponse] = []
    for medication, transaction_count, balance in rows:
        current_quantity = Decimal(balance or 0)
        response = _stock_response(
            medication,
            transaction_count,
            current_quantity,
            schedules_by_medication[medication.id],
            zone,
        )
        if response.stock_status in {"low", "out_of_stock"}:
            low_stock.append(response)
    return low_stock


def _active_dose_deduction(
    db: Session, dose_event_id: int
) -> StockTransaction | None:
    deductions = db.scalars(
        select(StockTransaction)
        .where(
            StockTransaction.dose_event_id == dose_event_id,
            StockTransaction.transaction_type == "dose_deduction",
        )
        .order_by(StockTransaction.id.desc())
    ).all()
    for deduction in deductions:
        reversed_transaction = db.scalar(
            select(StockTransaction.id)
            .where(StockTransaction.reversal_of_id == deduction.id)
            .limit(1)
        )
        if reversed_transaction is None:
            return deduction
    return None


def apply_taken_dose_stock(
    db: Session,
    event: DoseEvent,
    schedule: Schedule,
    medication: Medication,
) -> None:
    if _active_dose_deduction(db, event.id) is not None:
        return
    if medication.stock_unit is None:
        raise ConflictError(
            "Configure a stock quantity unit before recording a dose as taken"
        )
    if medication.stock_unit.casefold() != schedule.dose_unit.casefold():
        raise ConflictError(
            "Schedule dose unit does not match the medication stock unit"
        )

    transaction_count, current_quantity = _balance_and_count(
        db, medication.id
    )
    if transaction_count == 0 or current_quantity < schedule.dose_quantity:
        raise ConflictError("Insufficient stock to record this dose as taken")

    db.add(
        StockTransaction(
            medication_id=medication.id,
            transaction_type="dose_deduction",
            quantity=schedule.dose_quantity,
            reason=f"Dose event {event.id} marked taken",
            dose_event_id=event.id,
        )
    )


def reverse_taken_dose_stock(
    db: Session,
    event: DoseEvent,
    medication: Medication,
) -> None:
    deduction = _active_dose_deduction(db, event.id)
    if deduction is None:
        return
    db.add(
        StockTransaction(
            medication_id=medication.id,
            transaction_type="dose_reversal",
            quantity=deduction.quantity,
            reason=f"Reversal of dose event {event.id} deduction",
            dose_event_id=event.id,
            reversal_of_id=deduction.id,
        )
    )

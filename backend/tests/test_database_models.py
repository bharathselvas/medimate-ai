from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal
import stat

import pytest
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, sessionmaker

from app.database.base import Base
from app.database.session import create_database_engine
from app.models import (
    Allergy,
    Condition,
    DoseEvent,
    Medication,
    Prescription,
    PrescriptionItem,
    Profile,
    Schedule,
    StockTransaction,
)


@pytest.fixture
def db_session(tmp_path):
    database_engine = create_database_engine(
        f"sqlite:///{tmp_path / 'test_database.db'}"
    )
    Base.metadata.create_all(database_engine)
    test_session_factory = sessionmaker(
        bind=database_engine, autoflush=False, expire_on_commit=False
    )
    with test_session_factory() as session:
        yield session
    database_engine.dispose()


def add_medication(session: Session, **overrides) -> Medication:
    values = {
        "medicine_name": "Example Medicine",
        "strength": "10 mg",
        "dosage": Decimal("1"),
        "dosage_unit": "tablet",
        "frequency": "twice daily",
        "start_date": date(2026, 1, 1),
    }
    values.update(overrides)
    medication = Medication(**values)
    session.add(medication)
    session.flush()
    return medication


def test_profile_is_singleton_and_timestamps_are_utc(db_session: Session) -> None:
    profile = Profile(full_name="Test Profile", timezone="America/Los_Angeles")
    db_session.add(profile)
    db_session.commit()

    assert profile.id == 1
    assert profile.created_at.tzinfo == timezone.utc

    db_session.add(Profile(full_name="Second Profile"))
    with pytest.raises(IntegrityError):
        db_session.commit()
    db_session.rollback()


def test_allergies_and_conditions_can_be_created(db_session: Session) -> None:
    allergy = Allergy(name="Example allergen", reaction="Rash", severity="mild")
    condition = Condition(
        name="Example condition",
        diagnosed_date=date(2025, 5, 1),
        notes="Test data only",
    )
    db_session.add_all([allergy, condition])
    db_session.commit()

    assert allergy.id is not None
    assert condition.id is not None
    assert condition.diagnosed_date == date(2025, 5, 1)


def test_prescription_items_default_to_review_required(db_session: Session) -> None:
    prescription = Prescription(
        original_image_path="/tmp/example.jpg",
        original_filename="example.jpg",
        extracted_text="Extracted text is not verified.",
    )
    prescription.items.append(
        PrescriptionItem(
            medicine_name="Example Medicine",
            extraction_confidence=0.91,
        )
    )
    db_session.add(prescription)
    db_session.commit()

    item = prescription.items[0]
    assert prescription.status == "pending_review"
    assert item.verification_status == "needs_review"
    assert item.user_corrected is False
    assert item.prescription_id == prescription.id


def test_manual_and_confirmed_prescription_medications(db_session: Session) -> None:
    manual = add_medication(db_session, medicine_name="Manual Medicine")
    prescription = Prescription(
        original_image_path="/tmp/confirmed.jpg",
        original_filename="confirmed.jpg",
        status="confirmed",
    )
    item = PrescriptionItem(
        medicine_name="Confirmed Medicine",
        verification_status="verified",
        user_corrected=True,
    )
    prescription.items.append(item)
    db_session.add(prescription)
    db_session.flush()
    based_on_prescription = add_medication(
        db_session,
        medicine_name="Confirmed Medicine",
        prescription_item=item,
    )
    db_session.commit()

    assert manual.prescription_item_id is None
    assert based_on_prescription.prescription_item_id == item.id
    assert based_on_prescription.prescription_item.prescription.status == "confirmed"


def test_schedules_support_multiple_daily_times_and_dose_events(
    db_session: Session,
) -> None:
    medication = add_medication(db_session)
    morning = Schedule(
        medication=medication,
        scheduled_time=time(8, 0),
        dose_quantity=Decimal("1"),
        dose_unit="tablet",
        days_of_week=31,
        start_date=date(2026, 1, 1),
    )
    evening = Schedule(
        medication=medication,
        scheduled_time=time(20, 0),
        dose_quantity=Decimal("1"),
        dose_unit="tablet",
        days_of_week=31,
        start_date=date(2026, 1, 1),
    )
    db_session.add_all([morning, evening])
    db_session.flush()

    scheduled_at = datetime(2026, 1, 2, 8, tzinfo=timezone.utc)
    event = DoseEvent(
        schedule=morning,
        medication=medication,
        scheduled_at=scheduled_at,
    )
    db_session.add(event)
    db_session.commit()

    assert len(medication.schedules) == 2
    assert event.status == "scheduled"
    assert event.scheduled_at == scheduled_at


def test_dose_event_occurrences_are_unique_by_schedule_and_utc_time(
    db_session: Session,
) -> None:
    medication = add_medication(db_session)
    schedule = Schedule(
        medication=medication,
        scheduled_time=time(8, 0),
        dose_quantity=Decimal("1"),
        dose_unit="tablet",
        start_date=date(2026, 1, 1),
    )
    db_session.add(schedule)
    db_session.flush()
    occurrence = datetime(2026, 1, 2, 8, tzinfo=timezone.utc)
    db_session.add(
        DoseEvent(schedule=schedule, medication=medication, scheduled_at=occurrence)
    )
    db_session.commit()

    equivalent_utc_time = occurrence.astimezone(timezone(timedelta(hours=2)))
    db_session.add(
        DoseEvent(
            schedule=schedule,
            medication=medication,
            scheduled_at=equivalent_utc_time,
        )
    )
    with pytest.raises(IntegrityError):
        db_session.commit()
    db_session.rollback()


def test_stock_is_derived_from_transactions(db_session: Session) -> None:
    medication = add_medication(db_session)
    db_session.add_all(
        [
            StockTransaction(
                medication=medication,
                transaction_type="initial",
                quantity=Decimal("30"),
            ),
            StockTransaction(
                medication=medication,
                transaction_type="addition",
                quantity=Decimal("5"),
            ),
            StockTransaction(
                medication=medication,
                transaction_type="dose_deduction",
                quantity=Decimal("2"),
            ),
            StockTransaction(
                medication=medication,
                transaction_type="adjustment",
                quantity=Decimal("-1"),
                reason="Correction",
            ),
        ]
    )
    db_session.commit()

    assert medication.stock_on_hand == Decimal("32.000")
    assert db_session.scalar(
        select(Medication.stock_on_hand).where(Medication.id == medication.id)
    ) == Decimal("32.000")


def test_prescription_deletion_preserves_medication_history(
    db_session: Session,
) -> None:
    prescription = Prescription(
        original_image_path="/tmp/history.jpg",
        original_filename="history.jpg",
        status="confirmed",
    )
    item = PrescriptionItem(
        medicine_name="Historical Medicine",
        verification_status="verified",
    )
    prescription.items.append(item)
    db_session.add(prescription)
    db_session.flush()
    medication = add_medication(
        db_session,
        medicine_name="Historical Medicine",
        prescription_item=item,
    )
    db_session.delete(prescription)
    db_session.commit()

    assert db_session.get(Medication, medication.id) is not None
    assert medication.prescription_item_id is None
    assert db_session.scalar(select(PrescriptionItem.id)) is None


def test_discontinuation_keeps_dose_history(db_session: Session) -> None:
    medication = add_medication(db_session)
    schedule = Schedule(
        medication=medication,
        scheduled_time=time(8),
        dose_quantity=Decimal("1"),
        dose_unit="tablet",
        start_date=date(2026, 1, 1),
    )
    event = DoseEvent(
        schedule=schedule,
        medication=medication,
        scheduled_at=datetime(2026, 1, 2, 8, tzinfo=timezone.utc),
        actual_taken_at=datetime(2026, 1, 2, 8, 5, tzinfo=timezone.utc),
        status="taken",
    )
    medication.status = "discontinued"
    medication.discontinued_at = datetime(2026, 1, 3, 12, tzinfo=timezone.utc)
    db_session.add_all([schedule, event])
    db_session.commit()

    assert db_session.get(DoseEvent, event.id).status == "taken"
    assert db_session.get(Medication, medication.id).status == "discontinued"


def test_foreign_keys_and_status_constraints_are_enforced(
    db_session: Session,
) -> None:
    db_session.add(
        StockTransaction(
            medication_id=999,
            transaction_type="initial",
            quantity=Decimal("10"),
        )
    )
    with pytest.raises(IntegrityError):
        db_session.commit()
    db_session.rollback()

    first_medication = add_medication(db_session, medicine_name="First")
    other_medication = add_medication(db_session, medicine_name="Other")
    schedule = Schedule(
        medication=first_medication,
        scheduled_time=time(8),
        dose_quantity=Decimal("1"),
        dose_unit="tablet",
        start_date=date(2026, 1, 1),
    )
    db_session.add(schedule)
    db_session.flush()
    db_session.add(
        DoseEvent(
            schedule=schedule,
            medication=other_medication,
            scheduled_at=datetime(2026, 1, 2, 8, tzinfo=timezone.utc),
        )
    )
    with pytest.raises(IntegrityError):
        db_session.commit()
    db_session.rollback()

    db_session.add(
        Prescription(
            original_image_path="/tmp/invalid.jpg",
            original_filename="invalid.jpg",
            status="unreviewed",
        )
    )
    with pytest.raises(IntegrityError):
        db_session.commit()
    db_session.rollback()


def test_data_persists_after_session_reconnect(tmp_path) -> None:
    database_path = tmp_path / "persistent.db"
    database_engine = create_database_engine(f"sqlite:///{database_path}")
    Base.metadata.create_all(database_engine)
    test_session_factory = sessionmaker(bind=database_engine, expire_on_commit=False)

    with test_session_factory() as first_session:
        profile = Profile(full_name="Persistent Test Profile")
        first_session.add(profile)
        first_session.commit()
        profile_id = profile.id

    with test_session_factory() as second_session:
        reloaded = second_session.get(Profile, profile_id)
        assert reloaded.full_name == "Persistent Test Profile"

    database_engine.dispose()


def test_private_database_files_and_foreign_key_enforcement(tmp_path) -> None:
    data_directory = tmp_path / "private_data"
    database_path = data_directory / "medimate.db"
    database_engine = create_database_engine(
        f"sqlite:///{database_path}",
        private_directory=data_directory,
    )
    with database_engine.connect() as connection:
        assert connection.exec_driver_sql("PRAGMA foreign_keys").scalar_one() == 1

    assert stat.S_IMODE(data_directory.stat().st_mode) == 0o700
    assert stat.S_IMODE(database_path.stat().st_mode) == 0o600
    database_engine.dispose()

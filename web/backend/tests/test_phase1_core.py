from datetime import date, datetime, time, timedelta, timezone
import os
import subprocess
import sys

import pytest
from fastapi import HTTPException
from sqlalchemy import create_engine, select, text
from sqlalchemy.orm import Session

from app import main as m

UTC = timezone.utc


def workspace(tmp_path):
    engine = create_engine(f"sqlite:///{tmp_path / 'phase1.db'}")
    m.Base.metadata.create_all(engine)
    m.ensure_phase1_sqlite_columns(engine)
    session = Session(engine, expire_on_commit=False)
    user = m.User(email="phase1@example.test", password_hash="unused", profile=m.Profile(full_name="Synthetic", timezone="UTC"))
    session.add(user)
    session.commit()
    return engine, session, user


def medication(session, user, *, unit="tablet"):
    item = m.Medication(user_id=user.id, name="Synthetic medicine", strength="5 mg", dose_quantity=1, dose_unit=unit, start_date=date.today())
    session.add(item)
    session.commit()
    return item


def test_missed_window_is_persisted_unconfirmed_and_correctable(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    now = datetime(2026, 12, 9, 12, tzinfo=UTC)
    events = [
        m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=now + timedelta(minutes=10)),
        m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=now - timedelta(minutes=30)),
        m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=now - timedelta(minutes=180)),
    ]
    session.add_all(events); session.commit()
    m.reconcile_dose_lifecycle(session, user, now)
    assert [event.status for event in events] == ["upcoming", "overdue", "missed"]
    assert events[1].recorded_at is None and events[2].recorded_at is None
    m.mark_dose(events[2].id, m.DoseStatusIn(status="taken"), user, session)
    assert events[2].status == "taken" and events[2].recorded_at is not None
    assert session.scalar(select(m.StockTransaction).where(m.StockTransaction.dose_event_id == events[2].id)).unit == "tablet"
    session.close(); engine.dispose()


def test_timezone_gap_overlap_and_normal_wall_times():
    zone = m.ZoneInfo("America/New_York")
    normal = m.resolve_local_datetime(date(2026, 2, 1), time(8, 30), zone)
    assert normal == datetime(2026, 2, 1, 13, 30, tzinfo=UTC)
    # Spring gap shifts forward by the transition gap: 02:30 becomes 03:30 EDT.
    gap = m.resolve_local_datetime(date(2026, 3, 8), time(2, 30), zone)
    assert gap == datetime(2026, 3, 8, 7, 30, tzinfo=UTC)
    # Fall overlap chooses the earlier UTC occurrence (first 01:30, still EDT).
    overlap = m.resolve_local_datetime(date(2026, 11, 1), time(1, 30), zone)
    assert overlap == datetime(2026, 11, 1, 5, 30, tzinfo=UTC)


def test_recurring_schedule_reconciliation_after_timezone_change(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    start = date.today() + timedelta(days=2)
    schedule = m.add_schedule(m.ScheduleIn(medication_id=med.id, recurrence="daily", local_time="08:15", start_date=start), user, session)
    first = session.scalar(select(m.DoseEvent).where(m.DoseEvent.schedule_id == schedule["id"]))
    first_utc = first.scheduled_at.replace(tzinfo=UTC) if first.scheduled_at.tzinfo is None else first.scheduled_at.astimezone(UTC)
    assert first_utc.hour == 8
    original_instant = first_utc
    m.put_profile(m.ProfileIn(full_name="Synthetic", timezone="Asia/Kolkata"), user, session)
    new_events = session.scalars(select(m.DoseEvent).where(m.DoseEvent.schedule_id == schedule["id"]).order_by(m.DoseEvent.scheduled_at)).all()
    assert new_events and all((event.scheduled_at.replace(tzinfo=UTC) if event.scheduled_at.tzinfo is None else event.scheduled_at.astimezone(UTC)).hour == 2 for event in new_events)
    assert all((event.scheduled_at.replace(tzinfo=UTC) if event.scheduled_at.tzinfo is None else event.scheduled_at.astimezone(UTC)) != original_instant for event in new_events)
    session.close(); engine.dispose()


def test_schedule_edit_reconciles_only_stale_future_events(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    start = date.today() + timedelta(days=2)
    created = m.add_schedule(m.ScheduleIn(medication_id=med.id, recurrence="daily", local_time="08:00", start_date=start), user, session)
    old_events = session.scalars(select(m.DoseEvent).where(m.DoseEvent.schedule_id == created["id"])).all()
    old_times = {event.scheduled_at.replace(tzinfo=UTC) if event.scheduled_at.tzinfo is None else event.scheduled_at.astimezone(UTC) for event in old_events}
    update = m.ScheduleIn(medication_id=med.id, recurrence="daily", local_time="11:30", start_date=start)
    m.update_schedule(created["id"], update, user, session)
    new_events = session.scalars(select(m.DoseEvent).where(m.DoseEvent.schedule_id == created["id"])).all()
    new_times = {event.scheduled_at.replace(tzinfo=UTC) if event.scheduled_at.tzinfo is None else event.scheduled_at.astimezone(UTC) for event in new_events}
    assert len(new_events) == len(old_events)
    assert old_times.isdisjoint(new_times)
    assert all(stamp.hour == 11 and stamp.minute == 30 for stamp in new_times)
    session.close(); engine.dispose()


def test_stock_unknown_zero_units_and_dose_reversal(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    event = m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=m.NOW())
    session.add(event); session.commit()
    m.mark_dose(event.id, m.DoseStatusIn(status="taken"), user, session)
    m.mark_dose(event.id, m.DoseStatusIn(status="taken"), user, session)
    summary = m.stock(med.id, user, session)
    assert summary["known"] is False and summary["balance"] is None
    assert summary["ledger_balance"] == -1 and summary["negative"] is True
    assert len([x for x in summary["transactions"] if x["transaction_type"] == "dose_deduction"]) == 1
    with pytest.raises(HTTPException) as mismatch:
        m.change_stock(med.id, m.StockIn(quantity=4, transaction_type="addition", unit="capsule"), user, session)
    assert mismatch.value.status_code == 422
    m.change_stock(med.id, m.StockIn(quantity=0, transaction_type="inventory_count", unit="tablet"), user, session)
    summary = m.stock(med.id, user, session)
    assert summary["known"] is True and summary["balance"] == 0
    insufficient_event = m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=m.NOW() + timedelta(minutes=1))
    session.add(insufficient_event); session.commit()
    m.mark_dose(insufficient_event.id, m.DoseStatusIn(status="taken"), user, session)
    summary = m.stock(med.id, user, session)
    assert summary["known"] and summary["balance"] == -1 and summary["negative"]
    m.mark_dose(insufficient_event.id, m.DoseStatusIn(status="taken"), user, session)
    assert len([x for x in m.stock(med.id, user, session)["transactions"] if x.get("dose_event_id") == insufficient_event.id and x["transaction_type"] == "dose_deduction"]) == 1
    m.mark_dose(insufficient_event.id, m.DoseStatusIn(status="skipped"), user, session)
    assert m.stock(med.id, user, session)["balance"] == 0
    m.mark_dose(event.id, m.DoseStatusIn(status="skipped"), user, session)
    assert session.scalar(select(m.StockTransaction).where(m.StockTransaction.dose_event_id == event.id, m.StockTransaction.transaction_type == "dose_reversal")) is not None
    assert m.stock(med.id, user, session)["balance"] == 1
    session.close(); engine.dispose()


def test_stock_additions_adjustments_and_negative_inventory_are_audited(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    m.change_stock(med.id, m.StockIn(quantity=2, transaction_type="addition", unit="tablet"), user, session)
    m.change_stock(med.id, m.StockIn(quantity=-3, transaction_type="adjustment", unit="tablet", note="count correction"), user, session)
    summary = m.stock(med.id, user, session)
    assert summary["known"] and summary["balance"] == -1 and summary["negative"]
    assert len(summary["transactions"]) == 2
    session.close(); engine.dispose()


def test_additive_schema_and_restart_persistence_preserve_existing_rows(tmp_path, monkeypatch):
    legacy_file = tmp_path / "legacy.db"
    raw = create_engine(f"sqlite:///{legacy_file}")
    with raw.begin() as connection:
        connection.execute(text("CREATE TABLE stock_transactions (id INTEGER PRIMARY KEY, medication_id INTEGER, quantity FLOAT, transaction_type VARCHAR(32), note VARCHAR(300))"))
        connection.execute(text("INSERT INTO stock_transactions VALUES (1, 7, 4, 'addition', 'synthetic pre-migration row')"))
    m.ensure_phase1_sqlite_columns(raw)
    with raw.connect() as connection:
        row = connection.execute(text("SELECT quantity, note, unit, dose_event_id FROM stock_transactions WHERE id=1")).one()
    assert row == (4.0, "synthetic pre-migration row", "", None)
    raw.dispose()

    restart_dir = tmp_path / "restart-test"
    restart_dir.mkdir()
    db_file = restart_dir / "restart.db"
    engine = create_engine(f"sqlite:///{db_file}")
    m.Base.metadata.create_all(engine)
    m.ensure_phase1_sqlite_columns(engine)
    session = Session(engine, expire_on_commit=False)
    user = m.User(email="restart@example.test", password_hash="unused", profile=m.Profile(full_name="Restart", timezone="UTC"))
    session.add(user); session.commit()
    med = medication(session, user)
    session.add(m.Allergy(user_id=user.id, name="Synthetic allergy", reaction="Synthetic reaction")); session.commit()
    user_id, med_id = user.id, med.id
    session.close(); engine.dispose()
    reopened = create_engine(f"sqlite:///{db_file}")
    m.Base.metadata.create_all(reopened); m.ensure_phase1_sqlite_columns(reopened)
    with Session(reopened) as verify:
        assert verify.get(m.User, user_id) is not None
        assert verify.get(m.Medication, med_id).name == "Synthetic medicine"
        assert verify.scalar(select(m.Allergy).where(m.Allergy.user_id == user_id)).name == "Synthetic allergy"
    reopened.dispose()
    monkeypatch.chdir(tmp_path)
    assert m.stable_database_url("sqlite:///./data/medimate.db").endswith("backend/data/medimate.db")
    env = os.environ.copy()
    env.update({"DATABASE_URL": f"sqlite:///{db_file}", "UPLOAD_DIR": str(tmp_path / "uploads"), "DEMO_MODE": "false", "PYTHONPATH": str(m.BACKEND_DIR)})
    child = subprocess.run(
        [sys.executable, "-c", "from app.main import startup,SessionLocal,User,Medication; from sqlalchemy import select; startup(); s=SessionLocal(); print('PERSIST_OK' if s.scalar(select(User).where(User.email=='restart@example.test')) and s.scalar(select(Medication).where(Medication.name=='Synthetic medicine')) else 'PERSIST_FAIL'); s.close()"],
        cwd=tmp_path, env=env, check=True, capture_output=True, text=True,
    )
    assert child.stdout.strip() == "PERSIST_OK"


def test_sqlite_foreign_key_policy_preserves_doses_when_schedule_is_removed(tmp_path):
    engine, session, user = workspace(tmp_path)
    med = medication(session, user)
    sch = m.MedicationSchedule(user_id=user.id, medication_id=med.id, recurrence="daily", local_time="08:00", start_date=date.today(), weekday_values="")
    session.add(sch); session.flush()
    event = m.DoseEvent(user_id=user.id, medication_id=med.id, schedule_id=sch.id, scheduled_at=m.NOW())
    session.add(event); session.commit()
    assert session.execute(text("PRAGMA foreign_keys")).scalar_one() == 1
    session.delete(sch); session.commit(); session.refresh(event)
    assert event.schedule_id is None
    assert session.get(m.DoseEvent, event.id) is not None
    session.close(); engine.dispose()

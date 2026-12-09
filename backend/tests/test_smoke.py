"""Fast unit checks that do not need HTTP or external providers."""
from datetime import date
import uuid

import pytest
from fastapi import HTTPException

from app.main import Medication, MedicationIn, Profile, SessionLocal, User, add_med, owned, password_hash, startup


def test_medication_is_scoped_to_its_owner():
    startup()
    session = SessionLocal()
    try:
        a = User(email=f"a-{uuid.uuid4()}@example.test", password_hash=password_hash("secure-password"))
        a.profile = Profile(full_name="A")
        b = User(email=f"b-{uuid.uuid4()}@example.test", password_hash=password_hash("secure-password"))
        b.profile = Profile(full_name="B")
        session.add_all([a, b]); session.commit()
        medicine = add_med(MedicationIn(name="Scoped medicine", strength="10 mg", dose_quantity=1, start_date=date.today()), a, session)
        with pytest.raises(HTTPException) as denied:
            owned(session, Medication, medicine["id"], b)
        assert denied.value.status_code == 404
    finally:
        session.close()

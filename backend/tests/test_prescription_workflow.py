import json
from datetime import date
from types import SimpleNamespace

import pytest
from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy import create_engine, func, select
from sqlalchemy.orm import Session

from app import main as m


@pytest.fixture
def records(tmp_path, monkeypatch):
    engine = create_engine(f"sqlite:///{tmp_path / 'prescription.db'}")
    m.Base.metadata.create_all(engine)
    monkeypatch.setattr(m, "UPLOAD_DIR", tmp_path)
    with Session(engine, expire_on_commit=False) as session:
        user = m.User(email="synthetic@example.test", password_hash="unused", profile=m.Profile(full_name="Synthetic", timezone="Asia/Kolkata"))
        other = m.User(email="other@example.test", password_hash="unused", profile=m.Profile(full_name="Other"))
        session.add_all([user, other])
        session.commit()
        image = tmp_path / "synthetic.png"
        image.write_bytes(b"synthetic image placeholder")
        prescription = m.Prescription(user_id=user.id, filename="synthetic.png", stored_path=str(image), status="review_ready")
        session.add(prescription)
        session.commit()
        yield session, user, other, prescription, image
    engine.dispose()


def reviewed(name="Synthetic medicine", times=None):
    return m.ReviewedPrescriptionItem(name=name, strength="10 mg", dose_quantity=1, dose_unit="tablet", start_date=date.today(), schedule_times=times or [], recurrence="daily" if times else None)


def test_confirmation_creates_schedules_doses_and_history_once(records):
    session, user, other, prescription, image = records
    result = m.confirm_prescription(prescription.id, [reviewed(times=["08:00", "20:00"]), reviewed("Second synthetic medicine")], user, session)
    assert len(result) == 2
    assert session.scalar(select(func.count()).select_from(m.MedicationSchedule)) == 2
    assert session.scalar(select(func.count()).select_from(m.DoseEvent)) >= 2
    history = m.get_prescription(prescription.id, user, session)
    assert history["prescription"]["status"] == "confirmed"
    assert "stored_path" not in history["prescription"]
    assert len(history["items"]) == 2
    assert history["items"][0]["medication_id"] == result[0]["id"]
    with pytest.raises(HTTPException) as duplicate:
        m.confirm_prescription(prescription.id, [reviewed()], user, session)
    assert duplicate.value.status_code == 409
    session.rollback()
    assert session.scalar(select(func.count()).select_from(m.Medication)) == 2
    with pytest.raises(HTTPException) as foreign:
        m.get_prescription(prescription.id, other, session)
    assert foreign.value.status_code == 404
    with pytest.raises(HTTPException) as delete:
        m.delete_prescription(prescription.id, user, session)
    assert delete.value.status_code == 409
    m.delete_prescription_image(prescription.id, user, session)
    assert not image.exists()
    assert m.get_prescription(prescription.id, user, session)["prescription"]["status"] == "confirmed"


def test_confirmation_rolls_back_if_any_item_is_invalid(records):
    session, user, _, prescription, _ = records
    invalid = reviewed("Second synthetic medicine", times=["09:00"])
    invalid.recurrence = None
    with pytest.raises(HTTPException) as error:
        m.confirm_prescription(prescription.id, [reviewed(), invalid], user, session)
    assert error.value.status_code == 422
    assert session.scalar(select(func.count()).select_from(m.Medication)) == 0
    assert session.get(m.Prescription, prescription.id).status == "review_ready"


def test_unconfirmed_history_and_image_delete(records):
    session, user, other, prescription, image = records
    session.add(m.PrescriptionItem(user_id=user.id, prescription_id=prescription.id, data_json=json.dumps({"name": "Candidate"})))
    session.commit()
    assert m.get_prescription(prescription.id, user, session)["items"][0]["name"] == "Candidate"
    with pytest.raises(HTTPException):
        m.delete_prescription(prescription.id, other, session)
    m.delete_prescription(prescription.id, user, session)
    assert not image.exists()
    assert session.get(m.Prescription, prescription.id) is None
    assert session.scalar(select(func.count()).select_from(m.PrescriptionItem)) == 0


def test_extraction_persists_candidates_without_creating_medicines(records, monkeypatch):
    from google import genai
    session, user, _, prescription, _ = records
    monkeypatch.setattr(m, "GEMINI_KEY", "synthetic-test-key")
    class Client:
        def __init__(self, **kwargs): self.models = self
        def generate_content(self, **kwargs):
            return SimpleNamespace(text=json.dumps({"items": [{"name": "Synthetic candidate", "strength": "5 mg", "dose_quantity": "1", "timing": "morning", "duration": "", "source_text": "Synthetic candidate 5 mg", "confidence": "medium", "uncertainty": "", "generic_name": "", "dosage_form": "", "route": "", "dose_unit": "", "frequency": "", "instructions": ""}], "warnings": []}))
    monkeypatch.setattr(genai, "Client", Client)
    extraction=m.extract_prescription(prescription.id, user, session)
    assert extraction["review_required"] is True
    assert extraction["items"][0]["timing"] == "morning"
    assert m.get_prescription(prescription.id, user, session)["items"][0]["name"] == "Synthetic candidate"
    assert session.scalar(select(func.count()).select_from(m.Medication)) == 0


def test_label_information_requires_exact_name_and_source(records, monkeypatch):
    from urllib import request
    from io import BytesIO
    session, user, other, _, _ = records
    med=m.Medication(user_id=user.id,name="SyntheticBrand",generic_name="Synthetic ingredient",strength="5 mg",dose_quantity=1,dose_unit="tablet",start_date=date.today())
    session.add(med);session.commit()
    class Response(BytesIO): pass
    monkeypatch.setattr(request,"urlopen",lambda url,timeout: Response(json.dumps({"results":[{"openfda":{"generic_name":["Different ingredient"],"spl_set_id":["00000000-0000-0000-0000-000000000001"]},"adverse_reactions":["Incorrect label"]}]}).encode()))
    assert m.label_information(med.id,user,session)["status"]=="unavailable"
    with pytest.raises(HTTPException) as denied:m.label_information(med.id,other,session)
    assert denied.value.status_code==404
    monkeypatch.setattr(request,"urlopen",lambda url,timeout: Response(json.dumps({"results":[{"openfda":{"generic_name":["Synthetic ingredient"],"spl_set_id":["00000000-0000-0000-0000-000000000001"]},"adverse_reactions":["A source-backed adverse reaction excerpt."]}]}).encode()))
    info=m.label_information(med.id,user,session)
    assert info["status"]=="source_excerpt" and "dailymed.nlm.nih.gov" in info["source"]


def test_safety_uses_recorded_names_without_claiming_clinical_clearance(records):
    session, user, _, _, _ = records
    session.add_all([
        m.Medication(user_id=user.id,name="Synthetic A",generic_name="test ingredient",strength="5 mg",dose_quantity=1,dose_unit="tablet",start_date=date.today()),
        m.Medication(user_id=user.id,name="Synthetic B",generic_name="test ingredient",strength="5 mg",dose_quantity=1,dose_unit="tablet",start_date=date.today()),
        m.Allergy(user_id=user.id,name="Synthetic A",reaction="Synthetic reaction"),
    ])
    session.commit()
    result=m.safety(user,session)
    assert result["duplicate_ingredients"]==[["Synthetic A","Synthetic B"]]
    assert result["allergy_name_matches"]==[{"medicine":"Synthetic A","allergy":"Synthetic A"}]
    assert result["interaction_checking"]=="Drug interaction checking is unavailable."


def test_gemini_retry_is_bounded_to_transient_failures(monkeypatch):
    calls=[]
    class Transient(Exception):
        code=503
    class Permanent(Exception):
        code=403
    class Models:
        def generate_content(self, **kwargs):
            calls.append(kwargs)
            if len(calls)==1:raise Transient()
            return SimpleNamespace(text="synthetic response")
    monkeypatch.setattr(m.sleep_time,"sleep",lambda _:None)
    assert m.gemini_generate_with_retry(SimpleNamespace(models=Models()),model="synthetic").text=="synthetic response"
    assert len(calls)==2
    class Denied:
        def generate_content(self, **kwargs):raise Permanent()
    with pytest.raises(Permanent):m.gemini_generate_with_retry(SimpleNamespace(models=Denied()),model="synthetic")


def test_explicit_duplicate_update_reuses_medication_and_schedule(records):
    session,user,_,prescription,_=records
    med=m.Medication(user_id=user.id,name="Synthetic medicine",strength="10 mg",dose_quantity=1,dose_unit="tablet",start_date=date.today())
    session.add(med);session.flush()
    schedule=m.MedicationSchedule(user_id=user.id,medication_id=med.id,recurrence="daily",local_time="08:00",start_date=date.today())
    session.add(schedule);session.commit()
    item=reviewed(times=["08:00"])
    item.duplicate_action="update"
    item.existing_medication_id=med.id
    result=m.confirm_prescription(prescription.id,[item],user,session)
    assert result[0]["id"]==med.id
    assert session.scalar(select(func.count()).select_from(m.Medication))==1
    assert session.scalar(select(func.count()).select_from(m.MedicationSchedule))==1


def test_confirmed_times_do_not_require_matching_written_frequency(records):
    session,user,_,prescription,_=records
    item=reviewed(times=["08:00"])
    item.frequency="twice daily"
    result=m.confirm_prescription(prescription.id,[item],user,session)
    assert len(result)==1
    assert session.scalar(select(func.count()).select_from(m.Medication))==1
    assert session.scalar(select(func.count()).select_from(m.MedicationSchedule))==1


def test_blank_recurrence_without_times_saves_unscheduled_medicine(records):
    session,user,_,prescription,_=records
    item=m.ReviewedPrescriptionItem.model_validate({
        "name":"Unscheduled synthetic medicine","strength":"10 mg",
        "dose_quantity":1,"dose_unit":"tablet","start_date":date.today().isoformat(),
        "schedule_times":[],"recurrence":"",
    })
    assert item.recurrence is None
    m.confirm_prescription(prescription.id,[item],user,session)
    assert session.scalar(select(func.count()).select_from(m.Medication))==1
    assert session.scalar(select(func.count()).select_from(m.MedicationSchedule))==0


def test_review_rejects_amount_used_as_unit_or_frequency_used_as_form():
    base={"name":"Synthetic", "strength":"10 mg", "dose_quantity":1, "dose_unit":"tablet", "start_date":date.today()}
    with pytest.raises(ValidationError,match="Dose unit must be a unit"):
        m.ReviewedPrescriptionItem(**(base | {"dose_unit":"1"}))
    with pytest.raises(ValidationError,match="Medicine form must describe a form"):
        m.ReviewedPrescriptionItem(**(base | {"dosage_form":"daily"}))

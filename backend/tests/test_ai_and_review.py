from datetime import date
from types import SimpleNamespace
import pytest
from sqlalchemy import create_engine,select,func
from sqlalchemy.orm import Session
from fastapi import HTTPException
from app import main as m

@pytest.fixture
def workspace():
    engine=create_engine('sqlite://')
    m.Base.metadata.create_all(engine)
    with Session(engine,expire_on_commit=False) as s:
        user=m.User(email='ai@example.test',password_hash='unused',profile=m.Profile(full_name='Test',date_of_birth=date(1990,1,1)))
        s.add(user);s.commit()
        yield s,user
    engine.dispose()

def test_chat_respects_selected_categories_and_revocation(workspace,monkeypatch):
    from google import genai
    s,user=workspace
    captured=[]
    class Client:
        def __init__(self,**kwargs):self.models=self
        def generate_content(self,**kwargs):captured.append(kwargs['contents']);return SimpleNamespace(text='A general explanation.')
    monkeypatch.setattr(genai,'Client',Client);monkeypatch.setattr(m,'GEMINI_KEY','test-key')
    s.add(m.Allergy(user_id=user.id,name='UNIQUE_ALLERGY',reaction='Rash'))
    s.add(m.Condition(user_id=user.id,name='PRIVATE_CONDITION'));s.commit()
    m.set_consent(m.ConsentIn(personal_context=True,categories=['profile','allergies']),user,s)
    result=m.chat(m.ChatIn(message='Explain side effects'),user,s)
    assert '"age":' in captured[-1] and 'UNIQUE_ALLERGY' in captured[-1]
    assert 'PRIVATE_CONDITION' not in captured[-1]
    m.set_consent(m.ConsentIn(personal_context=False,categories=[]),user,s)
    m.chat(m.ChatIn(message='And what next?',conversation_id=result['conversation']['id']),user,s)
    assert 'UNIQUE_ALLERGY' not in captured[-1] and '"age":' not in captured[-1]
    assert 'Explain side effects' not in captured[-1]

def test_provider_failure_creates_no_messages(workspace,monkeypatch):
    from google import genai
    s,user=workspace
    class Client:
        def __init__(self,**kwargs):self.models=self
        def generate_content(self,**kwargs):raise TimeoutError()
    monkeypatch.setattr(genai,'Client',Client);monkeypatch.setattr(m,'GEMINI_KEY','test-key')
    with pytest.raises(HTTPException) as error:m.chat(m.ChatIn(message='Question'),user,s)
    assert error.value.status_code==503
    assert s.scalar(select(func.count()).select_from(m.Conversation))==0
    assert s.scalar(select(func.count()).select_from(m.ChatMessage))==0

def test_confirmation_cannot_duplicate_medicines(workspace):
    s,user=workspace
    prescription=m.Prescription(user_id=user.id,filename='test.png',stored_path='unused',status='review_ready')
    s.add(prescription);s.commit()
    item=m.MedicationIn(name='Reviewed',strength='10 mg',dose_quantity=1,start_date=date.today())
    assert len(m.confirm_prescription(prescription.id,[item],user,s))==1
    with pytest.raises(HTTPException) as error:m.confirm_prescription(prescription.id,[item],user,s)
    assert error.value.status_code==409
    s.rollback()
    assert s.scalar(select(func.count()).select_from(m.Medication))==1

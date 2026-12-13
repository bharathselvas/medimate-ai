import asyncio
import httpx
from sqlalchemy import create_engine
from sqlalchemy.orm import Session
from sqlalchemy.pool import StaticPool
from app.main import app,db,Base

def test_http_account_and_medication_isolation():
    engine=create_engine('sqlite://',connect_args={'check_same_thread':False},poolclass=StaticPool)
    Base.metadata.create_all(engine)
    from app import main
    original=main.SessionLocal
    main.SessionLocal=lambda:Session(engine,expire_on_commit=False)
    def database():
        with Session(engine,expire_on_commit=False) as session:yield session
    app.dependency_overrides[db]=database
    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url='http://test') as client:
            assert (await client.get('/api/medications')).status_code==401
            assert (await client.post('/api/auth/register',json={'email':'one@example.test','password':'test-password'})).status_code==200
            med=await client.post('/api/medications',json={'name':'Test','strength':'10 mg','dose_quantity':1,'start_date':'2026-12-09'})
            assert med.status_code==200
            identifier=med.json()['id']
            allergy=await client.post('/api/allergies',json={'name':'Synthetic allergy','reaction':'Initial'})
            assert allergy.status_code==200
            allergy_id=allergy.json()['id']
            edited_allergy=await client.put(f'/api/allergies/{allergy_id}',json={'name':'Synthetic allergy edited','reaction':'Updated'})
            assert edited_allergy.status_code==200 and edited_allergy.json()['reaction']=='Updated'
            condition=await client.post('/api/conditions',json={'name':'Synthetic condition','notes':'Initial'})
            assert condition.status_code==200
            condition_id=condition.json()['id']
            edited_condition=await client.put(f'/api/conditions/{condition_id}',json={'name':'Synthetic condition edited','notes':'Updated'})
            assert edited_condition.status_code==200 and edited_condition.json()['notes']=='Updated'
            old_token=client.cookies.get('medimate_session')
            await client.post('/api/auth/logout')
            assert (await client.get('/api/auth/me',headers={'Authorization':'Bearer '+old_token})).status_code==401
            assert (await client.post('/api/auth/register',json={'email':'two@example.test','password':'test-password'})).status_code==200
            assert (await client.get(f'/api/medications/{identifier}')).status_code==404
            assert (await client.put(f'/api/allergies/{allergy_id}',json={'name':'Cross user','reaction':''})).status_code==404
            assert (await client.put(f'/api/conditions/{condition_id}',json={'name':'Cross user','notes':''})).status_code==404
            assert (await client.get('/api/consent')).json()['categories']==''
    try:asyncio.run(run())
    finally:
        app.dependency_overrides.clear();main.SessionLocal=original;engine.dispose()

def test_http_notifications_scoping_and_dose_action():
    from datetime import datetime, timezone
    from app import notifications as n
    engine=create_engine('sqlite://',connect_args={'check_same_thread':False},poolclass=StaticPool)
    Base.metadata.create_all(engine)
    from app import main
    original=main.SessionLocal
    main.SessionLocal=lambda:Session(engine,expire_on_commit=False)
    def database():
        with Session(engine,expire_on_commit=False) as session:yield session
    app.dependency_overrides[db]=database
    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url='http://test') as client:
            assert (await client.get('/api/notifications/preferences')).status_code==401
            assert (await client.post('/api/auth/register',json={'email':'notif1@example.test','password':'test-password'})).status_code==200
            prefs=await client.get('/api/notifications/preferences')
            assert prefs.status_code==200 and prefs.json()['vapid_public_key']
            updated=await client.put('/api/notifications/preferences',json={'enabled':True,'lead_minutes':10,'ntfy_enabled':True,'ntfy_topic':'medimate-http-test','ntfy_token':'secret'})
            assert updated.status_code==200 and updated.json()['has_ntfy_token'] is True and 'secret' not in updated.text
            sub=await client.post('/api/notifications/subscriptions',json={'endpoint':'https://push.example.test/http-1','keys':{'p256dh':'p','auth':'a'},'device_label':'Watch'})
            assert sub.status_code==200
            sub_id=sub.json()['id']
            med=await client.post('/api/medications',json={'name':'Aspirin','strength':'75 mg','dose_quantity':1,'start_date':'2026-12-10'})
            med_id=med.json()['id']
            with Session(engine,expire_on_commit=False) as s:
                user_id=main.DoseEvent(user_id=1,medication_id=med_id,scheduled_at=datetime.now(timezone.utc),status='overdue')
                s.add(user_id);s.commit();dose_id=user_id.id
            tok=n.create_dose_action_token(main,1,dose_id,'taken')
            acted=await client.post(f'/api/notifications/dose-action?token={tok}')
            assert acted.status_code==200 and acted.json()['dose']['status']=='taken'
            assert (await client.post('/api/auth/register',json={'email':'notif2@example.test','password':'test-password'})).status_code==200
            assert (await client.delete(f'/api/notifications/subscriptions/{sub_id}')).status_code==404
    try:asyncio.run(run())
    finally:
        app.dependency_overrides.clear();main.SessionLocal=original;engine.dispose()

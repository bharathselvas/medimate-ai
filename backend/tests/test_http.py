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

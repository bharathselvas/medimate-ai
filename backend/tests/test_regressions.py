from datetime import date
from sqlalchemy import create_engine
from sqlalchemy.orm import Session
from app.main import Base,User,Profile,MedicationIn,add_med,StockIn,change_stock,stock,DoseEvent,DoseStatusIn,mark_dose,NOW,get_consent

def test_taken_correction_restores_stock():
    engine=create_engine('sqlite://')
    Base.metadata.create_all(engine)
    with Session(engine,expire_on_commit=False) as s:
        user=User(email='test@example.test',password_hash='unused',profile=Profile(full_name='Test'))
        s.add(user);s.commit()
        med=add_med(MedicationIn(name='Test',strength='10 mg',dose_quantity=2,start_date=date.today()),user,s)
        change_stock(med['id'],StockIn(quantity=10,transaction_type='addition'),user,s)
        event=DoseEvent(user_id=user.id,medication_id=med['id'],scheduled_at=NOW());s.add(event);s.commit()
        for status,expected in [('taken',8),('taken',8),('skipped',10),('taken',8)]:
            mark_dose(event.id,DoseStatusIn(status=status),user,s)
            assert stock(med['id'],user,s)['balance']==expected
        assert get_consent(user,s)=={'personal_context':False,'categories':''}

def test_schedule_reads_preserve_ids_and_stopping_removes_future():
    from datetime import timedelta
    from app.main import ScheduleIn,add_schedule,doses,delete_schedule,MedicationSchedule,DoseEvent
    from sqlalchemy import select
    engine=create_engine('sqlite://')
    Base.metadata.create_all(engine)
    with Session(engine,expire_on_commit=False) as s:
        user=User(email='schedule@example.test',password_hash='unused',profile=Profile(full_name='Test',timezone='UTC'))
        s.add(user);s.commit()
        med=add_med(MedicationIn(name='Test',strength='10 mg',dose_quantity=1,start_date=date.today()),user,s)
        schedule=add_schedule(ScheduleIn(medication_id=med['id'],recurrence='daily',local_time='12:00',start_date=date.today()+timedelta(days=1)),user,s)
        before=[x.id for x in s.scalars(select(DoseEvent)).all()]
        doses(user,s);doses(user,s)
        assert before==[x.id for x in s.scalars(select(DoseEvent)).all()]
        delete_schedule(schedule['id'],user,s)
        assert not s.scalars(select(DoseEvent)).all()

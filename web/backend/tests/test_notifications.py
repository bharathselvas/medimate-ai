from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace

import pytest
from fastapi import HTTPException
from sqlalchemy import create_engine, func, select
from sqlalchemy.orm import Session

from app import main as m
from app import notifications as n

UTC = timezone.utc


@pytest.fixture
def notif_workspace(tmp_path, monkeypatch):
    engine = create_engine(f"sqlite:///{tmp_path / 'notif.db'}")
    m.Base.metadata.create_all(engine)
    monkeypatch.setattr(m, "BACKEND_DIR", tmp_path)
    with Session(engine, expire_on_commit=False) as s:
        user = m.User(
            email="notif-a@example.test",
            password_hash="unused",
            profile=m.Profile(full_name="Notif User", timezone="UTC"),
        )
        other = m.User(
            email="notif-b@example.test",
            password_hash="unused",
            profile=m.Profile(full_name="Other User", timezone="UTC"),
        )
        s.add_all([user, other])
        s.commit()
        yield s, user, other
    engine.dispose()


def test_quiet_hours_daytime_and_overnight():
    overnight = m.NotificationPreference(user_id=1, quiet_hours_enabled=True, quiet_start="22:00", quiet_end="07:00")
    assert n.is_quiet_hours(overnight, datetime(2026, 12, 10, 23, 30, tzinfo=UTC))
    assert n.is_quiet_hours(overnight, datetime(2026, 12, 10, 6, 45, tzinfo=UTC))
    assert not n.is_quiet_hours(overnight, datetime(2026, 12, 10, 12, 0, tzinfo=UTC))

    daytime = m.NotificationPreference(user_id=1, quiet_hours_enabled=True, quiet_start="13:00", quiet_end="15:00")
    assert n.is_quiet_hours(daytime, datetime(2026, 12, 10, 14, 0, tzinfo=UTC))
    assert not n.is_quiet_hours(daytime, datetime(2026, 12, 10, 15, 0, tzinfo=UTC))


def test_preferences_token_masking_and_subscription_ownership(notif_workspace):
    s, user, other = notif_workspace
    saved = m.put_notification_preferences(
        n.NotificationPrefsIn(
            enabled=True,
            lead_minutes=10,
            ntfy_enabled=True,
            ntfy_topic="medimate-private-topic",
            ntfy_token="tk_secret_value",
            public_base_url="https://medimate.example.com",
        ),
        user,
        s,
    )
    assert saved["has_ntfy_token"] is True
    assert "tk_secret_value" not in str(saved)
    assert saved["vapid_public_key"]

    sub = m.subscribe_push(
        n.PushSubscriptionIn(
            endpoint="https://push.example.test/sub/1",
            keys={"p256dh": "pub-key", "auth": "auth-secret"},
            device_label="Pixel Watch",
        ),
        user,
        s,
    )
    with pytest.raises(HTTPException) as denied:
        m.delete_push_subscription(sub["id"], other, s)
    assert denied.value.status_code == 404
    assert m.delete_push_subscription(sub["id"], user, s) == {"ok": True}


def test_due_overdue_missed_low_stock_and_dedupe(notif_workspace, monkeypatch):
    s, user, _ = notif_workspace
    sent_web = []
    sent_ntfy = []

    import pywebpush

    def fake_webpush(**kwargs):
        sent_web.append(kwargs)

    class FakeResp:
        status_code = 200

    class FakeClient:
        def __init__(self, **kwargs):
            pass

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def post(self, url, content=None, headers=None):
            sent_ntfy.append({"url": url, "body": content.decode("utf-8"), "headers": headers})
            return FakeResp()

    import httpx

    monkeypatch.setattr(pywebpush, "webpush", fake_webpush)
    monkeypatch.setattr(httpx, "Client", FakeClient)

    med = m.Medication(
        user_id=user.id,
        name="Metformin",
        strength="500 mg",
        dose_quantity=1,
        dose_unit="tablet",
        instructions="With food",
        start_date=date(2026, 12, 1),
        low_stock_threshold=5,
    )
    s.add(med)
    s.flush()
    s.add(m.StockTransaction(user_id=user.id, medication_id=med.id, quantity=3, transaction_type="addition", unit="tablet"))
    base = datetime(2026, 12, 10, 8, 0, tzinfo=UTC)
    dose = m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=base, status="upcoming")
    s.add(dose)
    s.commit()

    m.put_notification_preferences(
        n.NotificationPrefsIn(
            enabled=True,
            lead_minutes=5,
            ntfy_enabled=True,
            ntfy_topic="medimate-watch-demo",
            public_base_url="https://medimate.example.com",
        ),
        user,
        s,
    )
    m.subscribe_push(
        n.PushSubscriptionIn(
            endpoint="https://push.example.test/device-a",
            keys={"p256dh": "k", "auth": "a"},
            device_label="Phone",
        ),
        user,
        s,
    )

    # 5 minutes before scheduled time -> due + low_stock fire once
    first = n.evaluate_user_notifications(m, s, user, now=base - timedelta(minutes=5))
    assert {item["kind"] for item in first} == {"due", "low_stock"}
    assert len(sent_web) == 2 and len(sent_ntfy) == 2
    due_ntfy = next(item for item in sent_ntfy if "Metformin" in item["headers"]["Title"])
    assert "Mark Taken" in due_ntfy["headers"]["Actions"]

    # Immediate repeat at exact scheduled time -> deduped, nothing new sent
    second = n.evaluate_user_notifications(m, s, user, now=base)
    assert second == []

    # 20 minutes after due -> overdue alert fires once
    third = n.evaluate_user_notifications(m, s, user, now=base + timedelta(minutes=20))
    assert [item["kind"] for item in third] == ["overdue"]

    # After grace period -> missed alert fires once
    fourth = n.evaluate_user_notifications(m, s, user, now=base + timedelta(minutes=m.MISSED_DOSE_GRACE_MINUTES + 5))
    assert [item["kind"] for item in fourth] == ["missed"]

    # Quiet hours suppress new dispatches
    m.put_notification_preferences(
        n.NotificationPrefsIn(
            enabled=True,
            quiet_hours_enabled=True,
            quiet_start="07:00",
            quiet_end="22:00",
            ntfy_enabled=True,
            ntfy_topic="medimate-watch-demo",
        ),
        user,
        s,
    )
    late_dose = m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=base + timedelta(hours=4), status="upcoming")
    s.add(late_dose)
    s.commit()
    assert n.evaluate_user_notifications(m, s, user, now=base + timedelta(hours=4)) == []


def test_signed_notification_action_marks_dose_and_updates_stock(notif_workspace):
    s, user, _ = notif_workspace
    med = m.Medication(user_id=user.id, name="Vitamin D3", strength="1000 IU", dose_quantity=1, dose_unit="capsule", start_date=date.today())
    s.add(med)
    s.flush()
    s.add(m.StockTransaction(user_id=user.id, medication_id=med.id, quantity=10, transaction_type="addition", unit="capsule"))
    dose = m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=m.NOW(), status="overdue")
    s.add(dose)
    s.commit()

    tok = n.create_dose_action_token(m, user.id, dose.id, "taken")
    res = m.notification_dose_action(s, token=tok)
    assert res["ok"] is True
    assert res["dose"]["status"] == "taken"
    assert m.stock(med.id, user, s)["balance"] == 9

    with pytest.raises(HTTPException) as tampered:
        m.notification_dose_action(s, token=tok + "tamper")
    assert tampered.value.status_code == 401


def test_expired_webpush_subscription_is_pruned(notif_workspace, monkeypatch):
    s, user, _ = notif_workspace
    import pywebpush

    def fake_gone(**kwargs):
        exc = pywebpush.WebPushException("Gone")
        exc.response = SimpleNamespace(status_code=410)
        raise exc

    monkeypatch.setattr(pywebpush, "webpush", fake_gone)
    m.subscribe_push(
        n.PushSubscriptionIn(
            endpoint="https://push.example.test/expired",
            keys={"p256dh": "k", "auth": "a"},
        ),
        user,
        s,
    )
    with pytest.raises(HTTPException) as err:
        m.test_notification(user, s)
    assert err.value.status_code == 502
    assert s.scalar(select(func.count()).select_from(m.PushSubscription)) == 0


def test_postgres_url_normalization():
    assert m.stable_database_url("postgres://u:p@h:5432/db").startswith("postgresql+psycopg://")
    assert m.stable_database_url("postgresql://u:p@h:5432/db").startswith("postgresql+psycopg://")


def test_meal_timing_included_in_due_notifications(notif_workspace, monkeypatch):
    s, user, _ = notif_workspace
    captured = []

    import pywebpush

    monkeypatch.setattr(pywebpush, "webpush", lambda **kw: captured.append(kw["data"]))
    med = m.Medication(
        user_id=user.id,
        name="Metformin",
        strength="500 mg",
        dose_quantity=1,
        dose_unit="tablet",
        meal_timing="Before food",
        start_date=date(2026, 12, 1),
    )
    s.add(med)
    s.flush()
    base = datetime(2026, 12, 10, 8, 0, tzinfo=UTC)
    s.add(m.DoseEvent(user_id=user.id, medication_id=med.id, scheduled_at=base, status="upcoming"))
    m.subscribe_push(
        n.PushSubscriptionIn(endpoint="https://push.example.test/meal", keys={"p256dh": "k", "auth": "a"}),
        user,
        s,
    )
    s.commit()

    n.evaluate_user_notifications(m, s, user, now=base)
    assert len(captured) == 1 and "Before food" in captured[0]

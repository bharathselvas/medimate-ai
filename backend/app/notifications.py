"""Phone and smartwatch notification delivery (Web Push VAPID + ntfy relay).

All user queries, subscriptions, preferences, and delivery records are strictly
scoped to the authenticated owner. Signed notification action tokens authorize
single-dose Taken/Skip updates directly from lock-screen and watch buttons.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import logging
import os
import re
import uuid
from datetime import datetime, time, timedelta
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlparse

from fastapi import HTTPException
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import select

logger = logging.getLogger("medimate.notifications")

TOPIC_RE = re.compile(r"^[A-Za-z0-9_-]{4,64}$")
TIME_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")


class NotificationPrefsIn(BaseModel):
    enabled: bool = True
    due_reminders: bool = True
    overdue_reminders: bool = True
    missed_reminders: bool = True
    low_stock_reminders: bool = True
    lead_minutes: int = Field(default=0, ge=0, le=60)
    quiet_hours_enabled: bool = False
    quiet_start: str = Field(default="22:00", pattern=r"^([01]\d|2[0-3]):[0-5]\d$")
    quiet_end: str = Field(default="07:00", pattern=r"^([01]\d|2[0-3]):[0-5]\d$")
    ntfy_enabled: bool = False
    ntfy_server_url: str = Field(default="https://ntfy.sh", max_length=255)
    ntfy_topic: str = Field(default="", max_length=80)
    ntfy_token: str | None = Field(default=None, max_length=255)
    public_base_url: str = Field(default="", max_length=255)

    @field_validator("ntfy_server_url")
    @classmethod
    def valid_ntfy_server(cls, value: str) -> str:
        cleaned = value.strip().rstrip("/") or "https://ntfy.sh"
        parsed = urlparse(cleaned)
        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            raise ValueError("ntfy server URL must be an http:// or https:// URL")
        return cleaned

    @field_validator("ntfy_topic")
    @classmethod
    def valid_ntfy_topic(cls, value: str) -> str:
        cleaned = value.strip()
        if cleaned and not TOPIC_RE.fullmatch(cleaned):
            raise ValueError("ntfy topic must be 4–64 letters, numbers, hyphens, or underscores")
        return cleaned

    @field_validator("public_base_url")
    @classmethod
    def valid_public_base(cls, value: str) -> str:
        cleaned = value.strip().rstrip("/")
        if not cleaned:
            return ""
        parsed = urlparse(cleaned)
        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            raise ValueError("App URL must start with http:// or https://")
        return cleaned


class PushSubscriptionIn(BaseModel):
    endpoint: str = Field(min_length=10, max_length=600)
    keys: dict[str, str]
    device_label: str = Field(default="Phone or browser", max_length=120)

    @field_validator("endpoint")
    @classmethod
    def valid_endpoint(cls, value: str) -> str:
        cleaned = value.strip()
        parsed = urlparse(cleaned)
        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            raise ValueError("Push subscription endpoint must be a valid URL")
        return cleaned

    @field_validator("keys")
    @classmethod
    def valid_keys(cls, value: dict[str, str]) -> dict[str, str]:
        if not value.get("p256dh") or not value.get("auth"):
            raise ValueError("Push subscription must include p256dh and auth keys")
        return {"p256dh": value["p256dh"].strip(), "auth": value["auth"].strip()}


class PushUnsubscribeIn(BaseModel):
    endpoint: str = Field(min_length=10, max_length=600)


class DoseActionIn(BaseModel):
    token: str = Field(min_length=10, max_length=1024)


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def _load_or_create_vapid_keys(m: Any) -> tuple[str, str, str]:
    """Return (public_b64url, private_b64url, subject) for Web Push VAPID."""
    subject = os.getenv("VAPID_SUBJECT", "mailto:admin@medimate.local").strip() or "mailto:admin@medimate.local"
    env_pub = os.getenv("VAPID_PUBLIC_KEY", "").strip()
    env_priv = os.getenv("VAPID_PRIVATE_KEY", "").strip()
    if env_pub and env_priv:
        return env_pub, env_priv, subject

    vapid_path = Path(m.BACKEND_DIR) / "data" / "vapid.json"
    if vapid_path.exists():
        try:
            saved = json.loads(vapid_path.read_text(encoding="utf-8"))
            if saved.get("public_key") and saved.get("private_key"):
                return saved["public_key"], saved["private_key"], subject
        except (OSError, ValueError):
            pass

    from cryptography.hazmat.primitives import serialization
    from py_vapid import Vapid02

    vapid = Vapid02()
    vapid.generate_keys()
    raw_pub = vapid.public_key.public_bytes(
        serialization.Encoding.X962,
        serialization.PublicFormat.UncompressedPoint,
    )
    raw_priv = vapid.private_key.private_numbers().private_value.to_bytes(32, "big")
    pub_b64 = _b64url(raw_pub)
    priv_b64 = _b64url(raw_priv)
    vapid_path.parent.mkdir(parents=True, exist_ok=True)
    vapid_path.write_text(
        json.dumps({"public_key": pub_b64, "private_key": priv_b64}, indent=2),
        encoding="utf-8",
    )
    return pub_b64, priv_b64, subject


def vapid_public_key(m: Any) -> str:
    return _load_or_create_vapid_keys(m)[0]


def _vapid_instance(m: Any):
    from py_vapid import Vapid02

    _, priv_b64, subject = _load_or_create_vapid_keys(m)
    padded = priv_b64 + "=" * (-len(priv_b64) % 4)
    return Vapid02.from_raw(padded.encode()), subject


def create_dose_action_token(m: Any, user_id: int, dose_id: int, action: str, expires_at: datetime | None = None) -> str:
    """Sign a single-dose Taken/Skip action token for lock-screen and watch buttons."""
    exp = int((expires_at or (m.NOW() + timedelta(hours=48))).timestamp())
    body = m.b64(
        json.dumps(
            {"purpose": "dose_action", "sub": str(user_id), "dose_id": dose_id, "action": action, "exp": exp},
            separators=(",", ":"),
        ).encode()
    ).decode()
    sig = m.b64(hmac.new(m.JWT_SECRET.encode(), body.encode(), hashlib.sha256).digest()).decode()
    return f"{body}.{sig}"


def verify_dose_action_token(m: Any, raw_token: str) -> tuple[int, int, str]:
    try:
        body, sig = raw_token.split(".", 1)
        expected = m.b64(hmac.new(m.JWT_SECRET.encode(), body.encode(), hashlib.sha256).digest()).decode()
        if not hmac.compare_digest(sig, expected):
            raise ValueError("Bad signature")
        data = json.loads(m.unb64(body))
        if data.get("purpose") != "dose_action" or data.get("action") not in {"taken", "skipped"}:
            raise ValueError("Invalid purpose")
        if float(data["exp"]) < m.NOW().timestamp():
            raise ValueError("Expired")
        return int(data["sub"]), int(data["dose_id"]), str(data["action"])
    except Exception as exc:
        raise HTTPException(401, "Invalid or expired notification action token") from exc


def get_or_default_prefs(m: Any, s: Any, user: Any) -> Any:
    prefs = s.scalar(select(m.NotificationPreference).where(m.NotificationPreference.user_id == user.id))
    if prefs:
        return prefs
    return m.NotificationPreference(
        user_id=user.id,
        enabled=True,
        due_reminders=True,
        overdue_reminders=True,
        missed_reminders=True,
        low_stock_reminders=True,
        lead_minutes=0,
        quiet_hours_enabled=False,
        quiet_start="22:00",
        quiet_end="07:00",
        ntfy_enabled=False,
        ntfy_server_url="https://ntfy.sh",
        ntfy_topic="",
        ntfy_token="",
        public_base_url="",
    )


def serialize_prefs(m: Any, s: Any, user: Any) -> dict[str, Any]:
    prefs = get_or_default_prefs(m, s, user)
    subs = s.scalars(
        select(m.PushSubscription)
        .where(m.PushSubscription.user_id == user.id)
        .order_by(m.PushSubscription.created_at.desc())
    ).all()
    return {
        "enabled": bool(prefs.enabled),
        "due_reminders": bool(prefs.due_reminders),
        "overdue_reminders": bool(prefs.overdue_reminders),
        "missed_reminders": bool(prefs.missed_reminders),
        "low_stock_reminders": bool(prefs.low_stock_reminders),
        "lead_minutes": int(prefs.lead_minutes),
        "quiet_hours_enabled": bool(prefs.quiet_hours_enabled),
        "quiet_start": prefs.quiet_start,
        "quiet_end": prefs.quiet_end,
        "ntfy_enabled": bool(prefs.ntfy_enabled),
        "ntfy_server_url": prefs.ntfy_server_url,
        "ntfy_topic": prefs.ntfy_topic,
        "has_ntfy_token": bool(prefs.ntfy_token),
        "public_base_url": prefs.public_base_url,
        "vapid_public_key": vapid_public_key(m),
        "subscriptions": [
            {
                "id": sub.id,
                "endpoint": sub.endpoint,
                "device_label": sub.device_label,
                "created_at": sub.created_at.isoformat() if sub.created_at else None,
                "last_used_at": sub.last_used_at.isoformat() if sub.last_used_at else None,
            }
            for sub in subs
        ],
    }


def _parse_hhmm(value: str) -> time:
    hh, mm = map(int, value.split(":"))
    return time(hh, mm)


def is_quiet_hours(prefs: Any, local_now: datetime) -> bool:
    if not prefs.quiet_hours_enabled:
        return False
    start = _parse_hhmm(prefs.quiet_start)
    end = _parse_hhmm(prefs.quiet_end)
    if start == end:
        return False
    cur = local_now.timetz().replace(tzinfo=None)
    if start < end:
        return start <= cur < end
    return cur >= start or cur < end


def _is_remote_reachable(url: str) -> bool:
    if not url:
        return False
    host = (urlparse(url).hostname or "").lower()
    return host not in {"", "localhost", "127.0.0.1", "0.0.0.0", "::1"}


def _send_web_push(m: Any, s: Any, subscriptions: list[Any], payload: dict[str, Any]) -> tuple[int, int, list[str]]:
    if not subscriptions:
        return 0, 0, []
    from pywebpush import WebPushException, webpush

    vapid, subject = _vapid_instance(m)
    sent, failed, errors = 0, 0, []
    encoded = json.dumps(payload, ensure_ascii=False)
    for sub in list(subscriptions):
        try:
            webpush(
                subscription_info={
                    "endpoint": sub.endpoint,
                    "keys": {"p256dh": sub.p256dh, "auth": sub.auth},
                },
                data=encoded,
                vapid_private_key=vapid,
                vapid_claims={"sub": subject},
                ttl=3600,
                headers={"Urgency": "high"},
                timeout=10,
            )
            sub.last_used_at = m.NOW()
            sent += 1
        except WebPushException as exc:
            status = exc.response.status_code if getattr(exc, "response", None) is not None else None
            if status in {404, 410}:
                s.delete(sub)
            failed += 1
            errors.append(f"WebPush {status or type(exc).__name__}")
        except Exception as exc:
            failed += 1
            errors.append(f"WebPush {type(exc).__name__}")
    return sent, failed, errors


def _send_ntfy(prefs: Any, alert: dict[str, Any]) -> tuple[bool, str | None]:
    if not (prefs.ntfy_enabled and prefs.ntfy_topic):
        return False, None
    import httpx

    server = prefs.ntfy_server_url.rstrip("/")
    url = f"{server}/{prefs.ntfy_topic}"
    title = re.sub(r"[\r\n]+", " ", alert["title"]).strip()[:180]
    headers: dict[str, str] = {
        "Title": title,
        "Priority": str(alert.get("priority", 4)),
        "Tags": alert.get("tags", "pill"),
    }
    if prefs.ntfy_token:
        headers["Authorization"] = f"Bearer {prefs.ntfy_token}"

    base_url = (prefs.public_base_url or "").strip().rstrip("/")
    if _is_remote_reachable(base_url):
        headers["Click"] = f"{base_url}{alert.get('url', '/schedule')}"
        actions = []
        for act_key, act_label in (("taken", "Mark Taken"), ("skipped", "Skip")):
            act_path = alert.get("action_paths", {}).get(act_key)
            if act_path:
                actions.append(f"http, {act_label}, {base_url}{act_path}, method=POST")
        if actions:
            headers["Actions"] = "; ".join(actions)

    try:
        with httpx.Client(timeout=6.0, follow_redirects=False) as client:
            resp = client.post(url, content=alert["body"].encode("utf-8"), headers=headers)
        if 200 <= resp.status_code < 300:
            return True, None
        return False, f"ntfy HTTP {resp.status_code}"
    except Exception as exc:
        return False, f"ntfy {type(exc).__name__}"


def _format_qty(value: float) -> str:
    return str(int(value)) if float(value).is_integer() else f"{value:g}"


def _badge_count_for_day(m: Any, s: Any, user: Any, local_day: Any, zone: Any) -> int:
    start = datetime.combine(local_day, time.min, zone).astimezone(m.UTC)
    end = datetime.combine(local_day + timedelta(days=1), time.min, zone).astimezone(m.UTC)
    events = s.scalars(
        select(m.DoseEvent).where(
            m.DoseEvent.user_id == user.id,
            m.DoseEvent.scheduled_at >= start,
            m.DoseEvent.scheduled_at < end,
            m.DoseEvent.recorded_at.is_(None),
            m.DoseEvent.status.in_(("overdue", "missed")),
        )
    ).all()
    return len(events)


def _deliver_alert(m: Any, s: Any, user: Any, prefs: Any, subs: list[Any], alert: dict[str, Any], badge_count: int) -> dict[str, Any]:
    channels: list[str] = []
    errors: list[str] = []

    if subs:
        action_urls = alert.get("action_paths", {})
        push_payload = {
            "title": alert["title"],
            "body": alert["body"],
            "tag": alert["tag"],
            "url": alert.get("url", "/schedule"),
            "badgeCount": badge_count,
            "requireInteraction": alert.get("kind") != "low_stock",
            "actions": [
                {"action": act["action"], "title": act["title"]}
                for act in alert.get("web_actions", [])
            ],
            "actionUrls": action_urls,
        }
        wp_sent, wp_failed, wp_errors = _send_web_push(m, s, subs, push_payload)
        if wp_sent:
            channels.append("web_push")
        if wp_failed:
            errors.extend(wp_errors)

    if prefs.ntfy_enabled and prefs.ntfy_topic:
        ntfy_ok, ntfy_err = _send_ntfy(prefs, alert)
        if ntfy_ok:
            channels.append("ntfy")
        elif ntfy_err:
            errors.append(ntfy_err)

    status = "sent" if channels else "failed"
    record = m.NotificationDelivery(
        user_id=user.id,
        kind=alert["kind"],
        target_type=alert["target_type"],
        target_id=alert["target_id"],
        dedupe_key=alert["dedupe_key"],
        title=alert["title"][:200],
        body=alert["body"][:500],
        channel=",".join(channels) or ("ntfy" if prefs.ntfy_enabled else "web_push"),
        status=status,
        detail="; ".join(errors)[:300],
        sent_at=m.NOW(),
    )
    s.add(record)
    return {
        "kind": alert["kind"],
        "title": alert["title"],
        "body": alert["body"],
        "channels": channels,
        "status": status,
        "errors": errors,
    }


def evaluate_user_notifications(m: Any, s: Any, user: Any, now: datetime | None = None) -> list[dict[str, Any]]:
    """Evaluate due/overdue/missed doses and low-stock alerts for one user."""
    now = now or m.NOW()
    if now.tzinfo is None:
        now = now.replace(tzinfo=m.UTC)

    prefs = get_or_default_prefs(m, s, user)
    if not prefs.enabled:
        return []

    subs = s.scalars(select(m.PushSubscription).where(m.PushSubscription.user_id == user.id)).all()
    has_ntfy = bool(prefs.ntfy_enabled and prefs.ntfy_topic)
    if not subs and not has_ntfy:
        return []

    zone = m.tz_for(s, user)
    local_now = now.astimezone(zone)
    if is_quiet_hours(prefs, local_now):
        return []

    meds = {
        med.id: med
        for med in s.scalars(select(m.Medication).where(m.Medication.user_id == user.id)).all()
    }
    m._reconcile_user_doses(user, s, zone, meds, now=now)
    candidates: list[dict[str, Any]] = []
    lead = timedelta(minutes=int(prefs.lead_minutes or 0))
    overdue_delay = (
        timedelta(minutes=min(15, max(1, m.MISSED_DOSE_GRACE_MINUTES // 2)))
        if m.MISSED_DOSE_GRACE_MINUTES > 0
        else timedelta(minutes=0)
    )
    missed_window_end = timedelta(minutes=m.MISSED_DOSE_GRACE_MINUTES + 30)

    unconfirmed = s.scalars(
        select(m.DoseEvent).where(
            m.DoseEvent.user_id == user.id,
            m.DoseEvent.recorded_at.is_(None),
            m.DoseEvent.status.in_(("upcoming", "overdue", "missed")),
        )
    ).all()

    for dose in unconfirmed:
        med = meds.get(dose.medication_id)
        if not med or med.status != "active":
            continue
        scheduled = dose.scheduled_at.replace(tzinfo=m.UTC) if dose.scheduled_at.tzinfo is None else dose.scheduled_at
        local_stamp = scheduled.astimezone(zone).strftime("%H:%M")
        dose_text = f"{_format_qty(med.dose_quantity)} {med.dose_unit}"
        meal_hint = f" · {med.meal_timing.strip()}" if getattr(med, "meal_timing", "").strip() else ""
        note_hint = f" · {med.instructions.strip()[:55]}" if med.instructions.strip() else ""

        taken_tok = create_dose_action_token(m, user.id, dose.id, "taken", scheduled + timedelta(hours=48))
        skip_tok = create_dose_action_token(m, user.id, dose.id, "skipped", scheduled + timedelta(hours=48))
        action_paths = {
            "taken": f"/api/notifications/dose-action?token={quote(taken_tok, safe='')}",
            "skipped": f"/api/notifications/dose-action?token={quote(skip_tok, safe='')}",
        }
        web_actions = [
            {"action": "taken", "title": "Mark Taken"},
            {"action": "skipped", "title": "Skip"},
        ]

        if prefs.due_reminders and dose.status in {"upcoming", "overdue"}:
            if scheduled - lead <= now <= scheduled + timedelta(minutes=10):
                title = (
                    f"In {prefs.lead_minutes}m: {med.name} {med.strength}"
                    if prefs.lead_minutes > 0 and now < scheduled
                    else f"Due now: {med.name} {med.strength}"
                )
                candidates.append(
                    {
                        "kind": "due",
                        "target_type": "dose_event",
                        "target_id": dose.id,
                        "dedupe_key": f"dose:{dose.id}:due:{prefs.lead_minutes}",
                        "tag": f"dose-{dose.id}",
                        "title": title,
                        "body": f"Take {dose_text} at {local_stamp}{meal_hint}{note_hint}",
                        "url": "/schedule",
                        "tags": "pill,alarm_clock",
                        "priority": 4,
                        "action_paths": action_paths,
                        "web_actions": web_actions,
                    }
                )

        if prefs.overdue_reminders and dose.status == "overdue" and now >= scheduled + overdue_delay:
            candidates.append(
                {
                    "kind": "overdue",
                    "target_type": "dose_event",
                    "target_id": dose.id,
                    "dedupe_key": f"dose:{dose.id}:overdue",
                    "tag": f"dose-{dose.id}",
                    "title": f"Overdue: {med.name} {med.strength}",
                    "body": f"Scheduled {local_stamp} · {dose_text}{meal_hint}{note_hint}",
                    "url": "/schedule",
                    "tags": "warning,pill",
                    "priority": 4,
                    "action_paths": action_paths,
                    "web_actions": web_actions,
                }
            )

        if prefs.missed_reminders and dose.status == "missed":
            if scheduled + timedelta(minutes=m.MISSED_DOSE_GRACE_MINUTES) <= now <= scheduled + missed_window_end:
                candidates.append(
                    {
                        "kind": "missed",
                        "target_type": "dose_event",
                        "target_id": dose.id,
                        "dedupe_key": f"dose:{dose.id}:missed",
                        "tag": f"dose-{dose.id}",
                        "title": f"Missed: {med.name} {med.strength}",
                        "body": f"Was due at {local_stamp}. Tap to mark Taken or Skip.",
                        "url": "/schedule",
                        "tags": "rotating_light,pill",
                        "priority": 4,
                        "action_paths": action_paths,
                        "web_actions": web_actions,
                    }
                )

    if prefs.low_stock_reminders:
        local_day = local_now.date()
        for med in meds.values():
            if med.status != "active" or med.low_stock_threshold is None:
                continue
            summary = m.stock(med.id, user, s)
            if summary["known"] and not summary["inconsistent"] and summary["balance"] <= med.low_stock_threshold:
                candidates.append(
                    {
                        "kind": "low_stock",
                        "target_type": "medication",
                        "target_id": med.id,
                        "dedupe_key": f"stock:{med.id}:{local_day.isoformat()}",
                        "tag": f"stock-{med.id}",
                        "title": f"Low stock: {med.name}",
                        "body": f"{_format_qty(summary['balance'])} {med.dose_unit} left (alert at {_format_qty(med.low_stock_threshold)}).",
                        "url": "/stock",
                        "tags": "package,warning",
                        "priority": 3,
                        "action_paths": {},
                        "web_actions": [],
                    }
                )

    if not candidates:
        return []

    existing_keys = set(
        s.scalars(
            select(m.NotificationDelivery.dedupe_key).where(
                m.NotificationDelivery.user_id == user.id,
                m.NotificationDelivery.dedupe_key.in_([c["dedupe_key"] for c in candidates]),
            )
        ).all()
    )
    badge_count = _badge_count_for_day(m, s, user, local_now.date(), zone)
    results = []
    for alert in candidates:
        if alert["dedupe_key"] in existing_keys:
            continue
        results.append(_deliver_alert(m, s, user, prefs, subs, alert, badge_count))
        existing_keys.add(alert["dedupe_key"])

    if results:
        s.commit()
    return results


def send_test_notification(m: Any, s: Any, user: Any) -> dict[str, Any]:
    """Send an immediate test notification across every configured channel."""
    prefs = get_or_default_prefs(m, s, user)
    subs = s.scalars(select(m.PushSubscription).where(m.PushSubscription.user_id == user.id)).all()
    has_ntfy = bool(prefs.ntfy_enabled and prefs.ntfy_topic)
    if not subs and not has_ntfy:
        raise HTTPException(
            422,
            "Enable browser/phone Web Push on this device or configure an ntfy topic before sending a test notification.",
        )

    zone = m.tz_for(s, user)
    local_now = m.NOW().astimezone(zone)
    badge_count = _badge_count_for_day(m, s, user, local_now.date(), zone)
    alert = {
        "kind": "test",
        "target_type": "system",
        "target_id": user.id,
        "dedupe_key": f"test:{user.id}:{uuid.uuid4().hex}",
        "tag": "medimate-test",
        "title": "MediMate test alert",
        "body": f"Phone and smartwatch alerts are working ({local_now.strftime('%H:%M')}).",
        "url": "/schedule",
        "tags": "white_check_mark,pill",
        "priority": 3,
        "action_paths": {},
        "web_actions": [],
    }
    delivery = _deliver_alert(m, s, user, prefs, subs, alert, badge_count)
    s.commit()
    if delivery["status"] != "sent":
        detail = "; ".join(delivery["errors"]) or "No configured notification channel accepted the test alert"
        raise HTTPException(502, f"Test notification could not be delivered: {detail}")
    return delivery


def dispatch_all_users(m: Any, now: datetime | None = None) -> int:
    """Poll all users with active subscriptions or ntfy topics."""
    s = m.SessionLocal()
    sent_count = 0
    try:
        user_ids = set(s.scalars(select(m.PushSubscription.user_id)).all()) | set(
            s.scalars(
                select(m.NotificationPreference.user_id).where(
                    m.NotificationPreference.ntfy_enabled == True,
                    m.NotificationPreference.ntfy_topic != "",
                )
            ).all()
        )
        for uid in sorted(user_ids):
            user = s.get(m.User, uid)
            if not user:
                continue
            try:
                sent_count += sum(1 for r in evaluate_user_notifications(m, s, user, now) if r["status"] == "sent")
            except Exception:
                s.rollback()
                logger.exception("Notification dispatch failed for user %s", uid)
    finally:
        s.close()
    return sent_count

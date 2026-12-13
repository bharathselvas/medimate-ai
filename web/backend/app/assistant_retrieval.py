"""Scoped, deterministic facts for the medication assistant.

No provider call occurs here. All selectors include the authenticated user ID.
"""
import json
import re
from datetime import datetime, time, timedelta, timezone
from sqlalchemy import select


def intent_for(question: str) -> str | None:
    q = question.casefold().strip()
    if re.search(r"\b(safe for me|is .* safe|drug interaction|interactions?)\b", q): return "safety"
    if re.search(r"\b(already taken it|taken it|did i take (it|my medicine)|have i already taken it)\b", q): return "taken_it"
    if re.search(r"\b(discontinued|stopped taking)\b", q): return "discontinued"
    if re.search(r"\b(allerg(y|ies)|allergic)\b", q): return "allergies"
    if re.search(r"\b(conditions?|diagnos(es|is)|medical history)\b", q): return "conditions"
    if re.search(r"\b(low|running out|running low|refill|stock)\b", q): return "low_stock"
    if re.search(r"\b(tomorrow)\b", q): return "tomorrow"
    if re.search(r"\b(how many|count)\b.*\b(taken|doses?)\b.*\b(week|weekly)\b", q): return "week_taken"
    if re.search(r"\b(missed|overdue)\b", q): return "missed"
    if re.search(r"\b(next|coming up|upcoming)\b.*\b(dose|medicine|medication|one|take)\b|\bwhich one should i take next\b", q): return "next"
    if re.search(r"\b(history|recent doses?|recent medication)\b", q): return "history"
    if re.search(r"\b(taken today|have i taken today)\b", q): return "taken_today"
    if re.search(r"(?=.*\btoday\b)(?=.*\b(schedule|medicines?|medications?|doses?|take)\b)", q): return "today"
    if re.search(r"\b(what|which|show|list)\b.*\b(medicines?|medications?|drugs?)\b.*\b(taking|currently|active|on)\b|\bwhat medicines am i taking\b", q): return "active"
    return None


NEEDED = {
    "active": {"medications"}, "discontinued": {"medications"},
    "allergies": {"allergies"}, "conditions": {"conditions"},
    "low_stock": {"medications", "stock"},
    "today": {"medications", "schedule", "doses"},
    "tomorrow": {"medications", "schedule", "doses"},
    "next": {"medications", "schedule", "doses"},
    "taken_it": {"medications", "doses"},
    "missed": {"medications", "doses"},
    "taken_today": {"medications", "doses"},
    "week_taken": {"doses"}, "history": {"medications", "doses"},
}


def _stamp(value, zone):
    if value.tzinfo is None: value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(zone).strftime("%Y-%m-%d %H:%M %Z")


def _rows(m, s, model, user_id, *conditions):
    return s.scalars(select(model).where(model.user_id == user_id, *conditions)).all()


def factual_answer(m, s, user, intent, categories, conversation=None):
    """Return (answer, metadata) or None for a general Gemini question."""
    if intent == "safety":
        return ("Your records and the app's limited name checks cannot establish whether a medicine or combination is safe for you. Ask a pharmacist or clinician before changing treatment. If you have urgent symptoms, seek urgent local medical care.", {"intent": intent})
    if intent not in NEEDED: return None
    missing = NEEDED[intent] - categories
    if missing:
        return ("I need your permission for " + ", ".join(sorted(missing)) + " in Settings to answer from your records. I have not accessed those categories.", {"intent": intent, "permission_missing": sorted(missing)})
    zone = m.tz_for(s, user)
    now = m.NOW()
    today = now.astimezone(zone).date()
    med_rows = _rows(m, s, m.Medication, user.id) if "medications" in NEEDED[intent] else []
    med_by_id = {med.id: med for med in med_rows}
    def name(event): return med_by_id.get(event.medication_id).name if event.medication_id in med_by_id else "Unknown medication"
    def event_line(event):
        label = "missed window, unconfirmed" if event.status == "missed" and event.recorded_at is None else "overdue, unconfirmed" if event.status == "overdue" else event.status
        return f"{name(event)} — {_stamp(event.scheduled_at, zone)} — {label}"
    if intent in ("active", "discontinued"):
        status = "active" if intent == "active" else "discontinued"
        items = [med for med in med_rows if med.status == status and (status != "active" or med.start_date <= today and (med.end_date is None or med.end_date >= today))]
        if not items: return (f"You have no {status} medications recorded for this date.", {"intent": intent})
        return ("Your recorded " + status + " medications are:\n" + "\n".join(f"- {x.name}, {x.strength}; {x.dose_quantity:g} {x.dose_unit}; {x.frequency or 'frequency not recorded'}" + (f"; {x.meal_timing}" if getattr(x, "meal_timing", "") else "") for x in items), {"intent": intent})
    if intent in ("allergies", "conditions"):
        model = m.Allergy if intent == "allergies" else m.Condition
        rows = _rows(m, s, model, user.id)
        if not rows: return (f"You have no {intent} recorded.", {"intent": intent})
        field = "reaction" if intent == "allergies" else "notes"
        return ("Your recorded " + intent + ":\n" + "\n".join(f"- {x.name}" + (f" — {getattr(x,field)}" if getattr(x,field) else "") for x in rows), {"intent": intent})
    if intent == "low_stock":
        found=[]; unknown=[]
        for med in med_rows:
            if med.status != "active" or med.low_stock_threshold is None: continue
            item = m.stock(med.id, user, s)
            if not item["known"] or item["inconsistent"]: unknown.append(med.name); continue
            if item["balance"] <= med.low_stock_threshold:
                found.append(f"- {med.name}: {item['balance']:g} {item['unit']} recorded; threshold {med.low_stock_threshold:g}")
        answer = "Recorded low stock:\n" + "\n".join(found) if found else "No active medication with a reliable stock balance is below its recorded threshold."
        if unknown: answer += "\nStock could not be assessed reliably for: " + ", ".join(unknown) + "."
        return answer, {"intent": intent}
    if intent in ("today", "tomorrow"):
        day = today + timedelta(days=int(intent == "tomorrow"))
        events = m.doses(user, s, day)
        if not events: return (f"No scheduled doses are recorded for {day.isoformat()}.", {"intent": intent})
        return (f"Recorded doses for {day.isoformat()} ({zone.key}):\n" + "\n".join(f"- {e['medication']['name']} — {e['scheduled_at_local']} — " + ("missed window, unconfirmed" if e["status"] == "missed" and not e["recorded_at"] else "overdue, unconfirmed" if e["status"] == "overdue" else e["status"]) for e in events), {"intent": intent})
    if intent == "next":
        # This question has schedule consent; generate the current window first.
        m.doses(user, s, today)
    else:
        m.reconcile_dose_lifecycle(s,user)
        s.commit()
    if intent == "taken_today":
        start = datetime.combine(today,time.min,zone).astimezone(timezone.utc)
        end = datetime.combine(today+timedelta(days=1),time.min,zone).astimezone(timezone.utc)
        events=s.scalars(select(m.DoseEvent).where(m.DoseEvent.user_id==user.id,m.DoseEvent.status=="taken",m.DoseEvent.scheduled_at>=start,m.DoseEvent.scheduled_at<end).order_by(m.DoseEvent.scheduled_at)).all()
        if not events:return (f"No doses were marked Taken for {today.isoformat()}.",{"intent":intent})
        return (f"Doses marked Taken on {today.isoformat()} ({zone.key}):\n"+"\n".join("- "+event_line(event) for event in events),{"intent":intent})
    if intent == "next":
        event = s.scalar(select(m.DoseEvent).where(m.DoseEvent.user_id == user.id, m.DoseEvent.status == "upcoming", m.DoseEvent.scheduled_at > now).order_by(m.DoseEvent.scheduled_at))
        if not event: return ("No next scheduled dose is recorded in the generated schedule window.", {"intent": intent})
        return ("Your next recorded scheduled dose is " + event_line(event) + ". Confirm your plan before taking it.", {"intent": intent, "dose_event_id": event.id})
    if intent == "taken_it":
        event_id = None
        if conversation:
            previous = s.scalars(select(m.ChatMessage).where(m.ChatMessage.user_id == user.id, m.ChatMessage.conversation_id == conversation.id, m.ChatMessage.role == "assistant").order_by(m.ChatMessage.id.desc()).limit(6)).all()
            for turn in previous:
                try: event_id = json.loads(turn.sources or "{}").get("dose_event_id")
                except ValueError: continue
                if event_id: break
        if not event_id: return ("Which scheduled dose do you mean? Please ask about the next dose first or specify the medication and time.", {"intent": intent})
        event = s.scalar(select(m.DoseEvent).where(m.DoseEvent.id == event_id, m.DoseEvent.user_id == user.id))
        if not event: return ("That dose is no longer in your records. Please specify the medication and time.", {"intent": intent})
        return ("The recorded status for " + event_line(event) + ". A record does not prove physical intake unless you confirmed it.", {"intent": intent, "dose_event_id": event.id})
    start = datetime.combine(today - timedelta(days=today.weekday()), time.min, zone).astimezone(timezone.utc)
    if intent == "week_taken":
        end = datetime.combine(today + timedelta(days=1), time.min, zone).astimezone(timezone.utc)
        count = s.query(m.DoseEvent).filter(m.DoseEvent.user_id == user.id, m.DoseEvent.status == "taken", m.DoseEvent.scheduled_at >= start, m.DoseEvent.scheduled_at < end).count()
        return (f"You recorded {count} doses as Taken this week (Monday through {today.isoformat()}, {zone.key}). This reports app confirmations, not independently verified intake.", {"intent": intent})
    if intent in ("missed", "history"):
        query = select(m.DoseEvent).where(m.DoseEvent.user_id == user.id)
        if intent == "missed": query = query.where(m.DoseEvent.status.in_(("missed", "overdue")))
        rows = s.scalars(query.order_by(m.DoseEvent.scheduled_at.desc()).limit(10)).all()
        if not rows: return ("No " + ("missed-window or overdue" if intent == "missed" else "recent dose") + " records were found.", {"intent": intent})
        return ("Recent recorded " + ("missed-window and overdue doses" if intent == "missed" else "dose history") + f" ({zone.key}):\n" + "\n".join("- " + event_line(row) for row in rows), {"intent": intent})
    return None


def document_excerpts(m, s, user, question):
    """Bounded lexical excerpts with exact document identifiers; never instructions."""
    terms = {w for w in re.findall(r"[a-z0-9]{4,}", question.casefold()) if w not in {"what", "which", "about", "please", "explain", "could", "should"}}
    if not terms: return []
    docs = _rows(m, s, m.KnowledgeDocument, user.id)
    ranked=[]
    for doc in docs:
        text = doc.content.casefold()
        score = sum(text.count(term) + 2 * doc.title.casefold().count(term) for term in terms)
        if score == 0: continue
        positions = [text.find(term) for term in terms if term in text]
        pos = min(positions) if positions else 0
        start = max(0, pos - 250)
        ranked.append((score, doc.id, {"id": doc.id, "title": doc.title, "excerpt": doc.content[start:start + 700], "unverified": True}))
    ranked.sort(key=lambda x: (-x[0], x[1]))
    return [item for _, _, item in ranked[:3]]

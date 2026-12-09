import re
import time
from collections import defaultdict, deque
from datetime import date
from decimal import Decimal
from threading import Lock
from uuid import UUID

from sqlalchemy import case, func, select
from sqlalchemy.orm import Session

from app.database.types import utc_now
from app.models import (
    Allergy,
    ChatMessage,
    ChatSession,
    Condition,
    DoseEvent,
    Medication,
    Prescription,
    PrescriptionItem,
    Profile,
    StockTransaction,
)
from app.schemas.chat import (
    ChatMessageResponse,
    ChatSourceReference,
    ChatSessionResponse,
    ChatSessionSummary,
    ChatTurnResponse,
)
from app.services.errors import (
    ChatRateLimitError,
    ConflictError,
    NotFoundError,
)
from app.services.gemini import GeminiService
from app.services.knowledge_retrieval import (
    KnowledgeRetrievalResult,
    KnowledgeRetrievalService,
    should_retrieve_medical_knowledge,
)

_MAX_HISTORY_MESSAGES = 20
_MAX_HISTORY_CHARS = 12000
_MAX_CONTEXT_CHARS = 10000
_CHAT_CITATION_PATTERN = re.compile(r"\[(\d+)\]")
_MARKDOWN_URL_PATTERN = re.compile(r"\[([^\]]*)\]\(https?://[^)\s]+\)", re.IGNORECASE)
_URL_PATTERN = re.compile(r"https?://[^\s)<>\]]+", re.IGNORECASE)
_MEDICATION_TERMS = re.compile(
    r"\b(medicines?|medications?|meds|pills?|tablets?|capsules?|doses?|dosage|"
    r"prescriptions?|taking|take|missed|side effect|strength|route)\b",
    re.IGNORECASE,
)
_ALLERGY_TERMS = re.compile(r"\b(allerg(?:y|ies|ic)|reaction)\b", re.IGNORECASE)
_CONDITION_TERMS = re.compile(
    r"\b(condition|diagnos(?:is|ed)|disease|medical history)\b", re.IGNORECASE
)
_ADHERENCE_TERMS = re.compile(
    r"\b(missed|taken|took|adherence|dose event|schedule|when should i take)\b",
    re.IGNORECASE,
)
_STOCK_TERMS = re.compile(
    r"\b(stock|refill|running out|run out|left|remaining|quantity)\b",
    re.IGNORECASE,
)
_AGE_TERMS = re.compile(r"\b(age|old am i|child|pediatric)\b", re.IGNORECASE)
_EMERGENCY_TERMS = re.compile(
    r"\b(can't breathe|cannot breathe|trouble breathing|difficulty breathing|"
    r"chest pain|unconscious|can't wake|cannot wake|overdose|anaphylax(?:is|tic)|"
    r"severe allergic reaction|stroke symptoms|having a seizure|"
    r"may have overdosed|took too many|taken too many|poisoning|"
    r"heavy bleeding|choking|blue lips|self harm|suicid(?:e|al)|kill myself)\b",
    re.IGNORECASE,
)
_EMERGENCY_RESPONSE = (
    "This may be an emergency. Call your local emergency number or seek "
    "emergency medical care now. If possible, have someone stay with you; "
    "do not wait for a chatbot response."
)
_EMERGENCY_NOTICE = "Seek emergency medical care immediately."
_NO_RELEVANT_SOURCE_NOTICE = (
    "No relevant indexed medical source was found for this question; "
    "the information above is not a source-grounded or individualized assessment."
)


class ChatRateLimiter:
    """Process-local request window; suitable for this single-user local API."""

    def __init__(self, requests_per_minute: int) -> None:
        self._limit = requests_per_minute
        self._requests: dict[str, deque[float]] = defaultdict(deque)
        self._lock = Lock()

    def check(self, client_key: str) -> None:
        now = time.monotonic()
        with self._lock:
            requests = self._requests[client_key]
            while requests and now - requests[0] >= 60:
                requests.popleft()
            if len(requests) >= self._limit:
                raise ChatRateLimitError(
                    "Chat request limit reached; wait a minute and try again"
                )
            requests.append(now)


def _session_or_404(db: Session, session_id: int) -> ChatSession:
    session = db.get(ChatSession, session_id)
    if session is None or not session.is_active:
        raise NotFoundError("Chat session not found")
    return session


def _message_response(message: ChatMessage) -> ChatMessageResponse:
    return ChatMessageResponse(
        id=message.id,
        session_id=message.session_id,
        role=message.role,
        content=message.content,
        created_at=message.created_at,
        context_used=message.context_used,
        sources=message.source_references or [],
        rag_performed=message.rag_performed,
        knowledge_found=message.knowledge_found,
        safety_notice=message.safety_notice,
    )


def create_session(db: Session, title: str) -> ChatSessionSummary:
    session = ChatSession(title=title)
    db.add(session)
    db.commit()
    db.refresh(session)
    return ChatSessionSummary(
        id=session.id,
        title=session.title,
        created_at=session.created_at,
        updated_at=session.updated_at,
        is_active=session.is_active,
        message_count=0,
    )


def list_sessions(db: Session) -> list[ChatSessionSummary]:
    rows = db.execute(
        select(
            ChatSession,
            func.count(ChatMessage.id),
        )
        .outerjoin(ChatMessage, ChatMessage.session_id == ChatSession.id)
        .where(ChatSession.is_active.is_(True))
        .group_by(ChatSession.id)
        .order_by(ChatSession.updated_at.desc(), ChatSession.id.desc())
    ).all()
    return [
        ChatSessionSummary(
            id=session.id,
            title=session.title,
            created_at=session.created_at,
            updated_at=session.updated_at,
            is_active=session.is_active,
            message_count=count,
        )
        for session, count in rows
    ]


def get_session(db: Session, session_id: int) -> ChatSessionResponse:
    session = _session_or_404(db, session_id)
    messages = db.scalars(
        select(ChatMessage)
        .where(ChatMessage.session_id == session.id)
        .order_by(ChatMessage.id)
    ).all()
    return ChatSessionResponse(
        id=session.id,
        title=session.title,
        created_at=session.created_at,
        updated_at=session.updated_at,
        is_active=session.is_active,
        message_count=len(messages),
        messages=[_message_response(message) for message in messages],
    )


def delete_session(db: Session, session_id: int) -> None:
    session = _session_or_404(db, session_id)
    db.delete(session)
    db.commit()


def _age_on(date_of_birth: date, today: date) -> int:
    return (
        today.year
        - date_of_birth.year
        - ((today.month, today.day) < (date_of_birth.month, date_of_birth.day))
    )


def _personal_context(db: Session, user_message: str) -> tuple[str, list[str]]:
    medication_names = db.scalars(
        select(Medication.medicine_name)
        .outerjoin(
            PrescriptionItem,
            Medication.prescription_item_id == PrescriptionItem.id,
        )
        .outerjoin(
            Prescription,
            PrescriptionItem.prescription_id == Prescription.id,
        )
        .where(
            (Medication.prescription_item_id.is_(None))
            | (Prescription.status == "confirmed")
        )
        .order_by(Medication.id.desc())
        .limit(30)
    ).all()
    mentioned_medications = {
        name
        for name in medication_names
        if len(name.strip()) >= 3 and name.casefold() in user_message.casefold()
    }
    medication_intent = bool(
        _MEDICATION_TERMS.search(user_message) or mentioned_medications
    )
    adherence_intent = bool(_ADHERENCE_TERMS.search(user_message))
    condition_names = db.scalars(select(Condition.name).limit(50)).all()
    mentioned_conditions = {
        name
        for name in condition_names
        if len(name.strip()) >= 3 and name.casefold() in user_message.casefold()
    }
    allergy_names = db.scalars(select(Allergy.name).limit(50)).all()
    mentioned_allergies = {
        name
        for name in allergy_names
        if len(name.strip()) >= 3 and name.casefold() in user_message.casefold()
    }
    allergy_intent = (
        medication_intent
        or adherence_intent
        or bool(_ALLERGY_TERMS.search(user_message))
        or bool(mentioned_allergies)
    )
    condition_intent = (
        medication_intent
        or adherence_intent
        or bool(_CONDITION_TERMS.search(user_message))
        or bool(mentioned_conditions)
    )
    stock_intent = bool(_STOCK_TERMS.search(user_message))
    age_intent = bool(_AGE_TERMS.search(user_message))
    sections = [
        "Personal records below are user-recorded information, not independently "
        "medically verified. Missing records do not establish that a condition, "
        "allergy, or medication is absent."
    ]
    used: list[str] = []

    if age_intent or adherence_intent:
        profile = db.get(Profile, 1)
        if profile is not None:
            details: list[str] = []
            if age_intent and profile.date_of_birth is not None:
                details.append(f"age: {_age_on(profile.date_of_birth, date.today())}")
            elif age_intent:
                details.append("age: not recorded")
            if adherence_intent:
                details.append(f"timezone: {profile.timezone}")
            if details:
                sections.append("Profile: " + "; ".join(details))
                used.append("profile")
        elif age_intent:
            sections.append("Profile: no profile age information is recorded.")
            used.append("profile")

    medications: list[Medication] = []
    if medication_intent or adherence_intent or stock_intent:
        medications = db.scalars(
            select(Medication)
            .outerjoin(
                PrescriptionItem,
                Medication.prescription_item_id == PrescriptionItem.id,
            )
            .outerjoin(
                Prescription,
                PrescriptionItem.prescription_id == Prescription.id,
            )
            .where(
                (Medication.prescription_item_id.is_(None))
                | (Prescription.status == "confirmed")
            )
            .order_by(Medication.id.desc())
            .limit(30)
        ).all()
        if medication_intent:
            if mentioned_medications:
                medications = [
                    medication
                    for medication in medications
                    if medication.medicine_name in mentioned_medications
                ]
            if medications:
                med_lines = []
                for medication in medications:
                    med_lines.append(
                        "- "
                        + "; ".join(
                            [
                                f"name: {medication.medicine_name}",
                                f"generic name: {medication.generic_name or 'not recorded'}",
                                "active ingredients: "
                                + (
                                    ", ".join(
                                        str(item.get("name", ""))
                                        for item in medication.active_ingredients
                                    )
                                    if medication.active_ingredients
                                    else "not recorded"
                                ),
                                f"strength: {medication.strength or 'not recorded'}",
                                f"dosage: {medication.dosage or 'not recorded'} "
                                f"{medication.dosage_unit or ''}".strip(),
                                f"route: {medication.route or 'not recorded'}",
                                f"frequency: {medication.frequency or 'not recorded'}",
                                f"instructions: {medication.instructions or 'not recorded'}",
                                f"status: {medication.status}",
                            ]
                        )
                    )
                sections.append("Medication records:\n" + "\n".join(med_lines))
                used.append("medications")
            else:
                sections.append("Medication records: none are recorded.")
                used.append("medications")

    if allergy_intent:
        allergy_query = select(Allergy).order_by(Allergy.id).limit(50)
        if mentioned_allergies and not (medication_intent or adherence_intent):
            allergy_query = allergy_query.where(Allergy.name.in_(mentioned_allergies))
        allergies = db.scalars(allergy_query).all()
        sections.append(
            "Allergy records:\n"
            + (
                "\n".join(
                    f"- {item.name}; reaction: {item.reaction or 'not recorded'}; "
                    f"severity: {item.severity or 'not recorded'}"
                    for item in allergies
                )
                if allergies
                else "No allergy records are present in MediMate."
            )
        )
        used.append("allergies")

    if condition_intent:
        condition_query = select(Condition).order_by(Condition.id).limit(50)
        if mentioned_conditions and not (medication_intent or adherence_intent):
            condition_query = condition_query.where(
                Condition.name.in_(mentioned_conditions)
            )
        conditions = db.scalars(condition_query).all()
        sections.append(
            "Condition records:\n"
            + (
                "\n".join(
                    f"- {item.name}; notes: {item.notes or 'not recorded'}"
                    for item in conditions
                )
                if conditions
                else "No condition records are present in MediMate."
            )
        )
        used.append("conditions")

    if adherence_intent:
        medication_ids = [item.id for item in medications]
        events = (
            db.execute(
                select(DoseEvent, Medication.medicine_name)
                .join(Medication, Medication.id == DoseEvent.medication_id)
                .where(DoseEvent.medication_id.in_(medication_ids))
                .order_by(DoseEvent.scheduled_at.desc(), DoseEvent.id.desc())
                .limit(10)
            ).all()
            if medication_ids
            else []
        )
        sections.append(
            "Recent dose records:\n"
            + (
                "\n".join(
                    f"- {name}: {event.status} at {event.scheduled_at.isoformat()}"
                    for event, name in events
                )
                if events
                else "No recent dose records are present for recorded medications."
            )
        )
        used.append("dose_history")

    if stock_intent:
        medication_ids = [item.id for item in medications]
        balances = (
            db.execute(
                select(
                    StockTransaction.medication_id,
                    func.sum(
                        case(
                            (
                                StockTransaction.transaction_type == "dose_deduction",
                                -StockTransaction.quantity,
                            ),
                            else_=StockTransaction.quantity,
                        )
                    ),
                    func.count(StockTransaction.id),
                )
                .where(StockTransaction.medication_id.in_(medication_ids))
                .group_by(StockTransaction.medication_id)
            ).all()
            if medication_ids
            else []
        )
        balance_by_medication = {
            medication_id: (Decimal(balance), count)
            for medication_id, balance, count in balances
        }
        stock_lines = [
            f"- {medication.medicine_name}: "
            + (
                f"{balance_by_medication[medication.id][0]} "
                f"{medication.stock_unit or ''}".strip()
                if medication.id in balance_by_medication
                else "quantity not recorded"
            )
            for medication in medications
        ]
        sections.append(
            "Stock records:\n"
            + (
                "\n".join(stock_lines)
                if stock_lines
                else "No stock records are present for recorded medications."
            )
        )
        used.append("stock")

    context = "\n\n".join(sections)
    if len(context) > _MAX_CONTEXT_CHARS:
        context = context[:_MAX_CONTEXT_CHARS]
    return context, used


def _begin_write(db: Session) -> None:
    db.rollback()
    db.connection().exec_driver_sql("BEGIN IMMEDIATE")


def _assistant_for_request(
    db: Session, user_message: ChatMessage
) -> ChatMessage | None:
    return db.scalar(
        select(ChatMessage).where(ChatMessage.reply_to_message_id == user_message.id)
    )


def _turn_response(
    session_id: int,
    user_message: ChatMessage,
    assistant_message: ChatMessage,
) -> ChatTurnResponse:
    return ChatTurnResponse(
        session_id=session_id,
        user_message=_message_response(user_message),
        assistant_message=_message_response(assistant_message),
        created_at=assistant_message.created_at,
        context_used=assistant_message.context_used or [],
        sources=assistant_message.source_references or [],
        rag_performed=assistant_message.rag_performed,
        knowledge_found=assistant_message.knowledge_found,
        safety_notice=assistant_message.safety_notice,
    )


def _sanitize_generated_citations(
    response_text: str,
    sources: list[ChatSourceReference],
) -> str:
    allowed = {source.citation_id for source in sources}
    response_text = _MARKDOWN_URL_PATTERN.sub(r"\1", response_text)
    response_text = _URL_PATTERN.sub("", response_text)

    def keep_valid_citation(match: re.Match[str]) -> str:
        return match.group(0) if match.group(1) in allowed else ""

    return _CHAT_CITATION_PATTERN.sub(keep_valid_citation, response_text).strip()


def _history(db: Session, session_id: int) -> list[tuple[str, str]]:
    messages = db.scalars(
        select(ChatMessage)
        .where(
            ChatMessage.session_id == session_id,
            (ChatMessage.role == "assistant")
            | (ChatMessage.processing_status == "completed"),
        )
        .order_by(ChatMessage.id.desc())
        .limit(_MAX_HISTORY_MESSAGES)
    ).all()
    history: list[tuple[str, str]] = []
    remaining = _MAX_HISTORY_CHARS
    for message in messages:
        if remaining <= 0:
            break
        content = message.content
        if message.role == "assistant" and message.source_references:
            content = _CHAT_CITATION_PATTERN.sub("", content)
        if len(content) > remaining:
            content = content[-remaining:]
        history.append((message.role, content))
        remaining -= len(content)
    history.reverse()
    return history


async def send_message(
    db: Session,
    session_id: int,
    content: str,
    client_request_id: UUID | None,
    gemini_service: GeminiService,
    retrieval_service: KnowledgeRetrievalService,
) -> ChatTurnResponse:
    _begin_write(db)
    try:
        session = _session_or_404(db, session_id)
        user_message = None
        if client_request_id is not None:
            user_message = db.scalar(
                select(ChatMessage).where(
                    ChatMessage.session_id == session_id,
                    ChatMessage.client_request_id == str(client_request_id),
                )
            )
            if user_message is not None:
                if user_message.content != content:
                    raise ConflictError(
                        "This client request ID was already used for another message"
                    )
                existing_reply = _assistant_for_request(db, user_message)
                if existing_reply is not None:
                    db.commit()
                    return _turn_response(session_id, user_message, existing_reply)
                if user_message.processing_status == "pending":
                    raise ConflictError("This chat message is already being processed")
                user_message.processing_status = "pending"
            else:
                user_message = None

        if user_message is None:
            user_message = ChatMessage(
                session_id=session_id,
                role="user",
                content=content,
                client_request_id=(
                    str(client_request_id) if client_request_id else None
                ),
                processing_status="pending",
            )
            db.add(user_message)
            db.flush()
        user_message_id = user_message.id
        db.commit()
    except Exception:
        db.rollback()
        raise

    if _EMERGENCY_TERMS.search(content):
        context_used: list[str] = []
        response_text = _EMERGENCY_RESPONSE
        safety_notice = _EMERGENCY_NOTICE
        knowledge_result = KnowledgeRetrievalResult(performed=False, chunks=[])
    else:
        try:
            context, context_used = _personal_context(db, content)
            history = _history(db, session_id)
            if should_retrieve_medical_knowledge(content):
                knowledge_result = await retrieval_service.retrieve(db, content)
            else:
                knowledge_result = KnowledgeRetrievalResult(
                    performed=False,
                    chunks=[],
                )
            response_text = await gemini_service.generate_chat_response(
                content,
                context,
                history,
                knowledge_context=knowledge_result.prompt_context(),
                knowledge_retrieval_performed=knowledge_result.performed,
            )
            if knowledge_result.performed and not knowledge_result.sources:
                response_text = (
                    f"{response_text.rstrip()}\n\n{_NO_RELEVANT_SOURCE_NOTICE}"
                )
            response_text = _sanitize_generated_citations(
                response_text,
                knowledge_result.sources,
            )
        except Exception:
            _mark_message_failed(db, user_message_id)
            raise
        safety_notice = None

    _begin_write(db)
    try:
        session = _session_or_404(db, session_id)
        user_message = db.get(ChatMessage, user_message_id)
        if user_message is None or user_message.processing_status != "pending":
            raise ConflictError("Chat message is no longer available")
        assistant_message = ChatMessage(
            session_id=session_id,
            role="assistant",
            content=response_text,
            reply_to_message_id=user_message.id,
            context_used=context_used,
            source_references=[
                source.model_dump(mode="json") for source in knowledge_result.sources
            ]
            or None,
            rag_performed=knowledge_result.performed,
            knowledge_found=bool(knowledge_result.sources),
            safety_notice=safety_notice,
        )
        user_message.processing_status = "completed"
        session.updated_at = utc_now()
        db.add(assistant_message)
        db.commit()
        db.refresh(user_message)
        db.refresh(assistant_message)
        return _turn_response(session_id, user_message, assistant_message)
    except Exception:
        db.rollback()
        raise


def _mark_message_failed(db: Session, message_id: int) -> None:
    _begin_write(db)
    try:
        message = db.get(ChatMessage, message_id)
        if message is not None and message.processing_status == "pending":
            message.processing_status = "failed"
            db.commit()
        else:
            db.rollback()
    except Exception:
        db.rollback()
        raise

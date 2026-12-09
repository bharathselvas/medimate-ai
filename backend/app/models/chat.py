from datetime import datetime
from typing import Any

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    ForeignKey,
    Index,
    Integer,
    JSON,
    String,
    Text,
    UniqueConstraint,
    false,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now


class ChatSession(Base):
    __tablename__ = "chat_sessions"
    __table_args__ = (
        CheckConstraint("length(trim(title)) > 0", name="title_not_blank"),
        Index("ix_chat_sessions_active_updated", "is_active", "updated_at"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    title: Mapped[str] = mapped_column(String(120), nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    updated_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now, onupdate=utc_now
    )
    is_active: Mapped[bool] = mapped_column(nullable=False, default=True)

    messages: Mapped[list["ChatMessage"]] = relationship(
        back_populates="session",
        cascade="all, delete-orphan",
        passive_deletes=True,
        order_by="ChatMessage.id",
    )


class ChatMessage(Base):
    __tablename__ = "chat_messages"
    __table_args__ = (
        CheckConstraint("role IN ('user', 'assistant')", name="role"),
        CheckConstraint(
            "processing_status IS NULL OR "
            "processing_status IN ('pending', 'completed', 'failed')",
            name="processing_status",
        ),
        CheckConstraint(
            "(role = 'user' AND reply_to_message_id IS NULL "
            "AND processing_status IS NOT NULL) OR "
            "(role = 'assistant' AND reply_to_message_id IS NOT NULL "
            "AND processing_status IS NULL)",
            name="message_role_fields",
        ),
        UniqueConstraint(
            "session_id",
            "client_request_id",
            name="uq_chat_messages_session_request",
        ),
        UniqueConstraint(
            "reply_to_message_id",
            name="uq_chat_messages_reply_to",
        ),
        Index("ix_chat_messages_session_created", "session_id", "created_at"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    session_id: Mapped[int] = mapped_column(
        ForeignKey("chat_sessions.id", ondelete="CASCADE"), nullable=False
    )
    role: Mapped[str] = mapped_column(String(16), nullable=False)
    content: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )
    client_request_id: Mapped[str | None] = mapped_column(String(36))
    processing_status: Mapped[str | None] = mapped_column(String(16))
    context_used: Mapped[list[str] | None] = mapped_column(JSON)
    source_references: Mapped[list[dict[str, Any]] | None] = mapped_column(JSON)
    rag_performed: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    knowledge_found: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    safety_notice: Mapped[str | None] = mapped_column(String(500))
    reply_to_message_id: Mapped[int | None] = mapped_column(
        ForeignKey("chat_messages.id", ondelete="CASCADE")
    )

    session: Mapped[ChatSession] = relationship(back_populates="messages")
    reply_to: Mapped["ChatMessage | None"] = relationship(
        remote_side="ChatMessage.id",
        foreign_keys=[reply_to_message_id],
    )

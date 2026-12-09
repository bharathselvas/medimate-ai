from datetime import datetime
from typing import Any

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    ForeignKey,
    Index,
    JSON,
    String,
    Text,
    UniqueConstraint,
    false,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.database.base import Base
from app.database.types import UTCDateTime, utc_now


class MedicationIdentity(Base):
    __tablename__ = "medication_identities"
    __table_args__ = (
        CheckConstraint(
            "length(trim(provider_identifier)) > 0",
            name="provider_identifier_not_blank",
        ),
        CheckConstraint(
            "length(trim(canonical_name)) > 0",
            name="canonical_name_not_blank",
        ),
        UniqueConstraint(
            "provider_key",
            "provider_identifier",
            name="uq_medication_identities_provider_identifier",
        ),
        Index("ix_medication_identities_term_type", "term_type"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    provider_key: Mapped[str] = mapped_column(
        ForeignKey("drug_data_providers.provider_key", ondelete="RESTRICT"),
        nullable=False,
    )
    provider_identifier: Mapped[str] = mapped_column(String(100), nullable=False)
    canonical_name: Mapped[str] = mapped_column(String(500), nullable=False)
    term_type: Mapped[str] = mapped_column(String(24), nullable=False)
    brand_name: Mapped[str | None] = mapped_column(String(200))
    generic_name: Mapped[str | None] = mapped_column(String(500))
    strength: Mapped[str | None] = mapped_column(String(200))
    dosage_form: Mapped[str | None] = mapped_column(String(200))
    route: Mapped[str | None] = mapped_column(String(100))
    source_url: Mapped[str] = mapped_column(String(1000), nullable=False)
    provider_version: Mapped[str | None] = mapped_column(String(100))
    observed_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )


class MedicationIdentityIngredient(Base):
    __tablename__ = "medication_identity_ingredients"
    __table_args__ = (
        CheckConstraint(
            "identity_id <> ingredient_identity_id",
            name="identity_ingredient_not_self",
        ),
        Index("ix_identity_ingredients_ingredient", "ingredient_identity_id"),
    )

    identity_id: Mapped[int] = mapped_column(
        ForeignKey("medication_identities.id", ondelete="CASCADE"),
        primary_key=True,
    )
    ingredient_identity_id: Mapped[int] = mapped_column(
        ForeignKey("medication_identities.id", ondelete="RESTRICT"),
        primary_key=True,
    )


class MedicationIdentityResolution(Base):
    __tablename__ = "medication_identity_resolutions"
    __table_args__ = (
        CheckConstraint(
            "status IN ('resolved', 'ambiguous', 'unresolved', 'unavailable')",
            name="identity_resolution_status",
        ),
        CheckConstraint(
            "(status = 'resolved' AND identity_id IS NOT NULL) OR "
            "(status <> 'resolved' AND identity_id IS NULL)",
            name="identity_resolution_identity_consistency",
        ),
        Index("ix_identity_resolutions_status", "status"),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    medication_id: Mapped[int] = mapped_column(
        ForeignKey("medications.id", ondelete="CASCADE"),
        nullable=False,
        unique=True,
    )
    identity_id: Mapped[int | None] = mapped_column(
        ForeignKey("medication_identities.id", ondelete="RESTRICT")
    )
    provider_key: Mapped[str] = mapped_column(
        ForeignKey("drug_data_providers.provider_key", ondelete="RESTRICT"),
        nullable=False,
    )
    status: Mapped[str] = mapped_column(String(16), nullable=False)
    original_medicine_name: Mapped[str] = mapped_column(String(200), nullable=False)
    candidate_identities: Mapped[list[dict[str, Any]]] = mapped_column(
        JSON, nullable=False, default=list
    )
    provider_version: Mapped[str | None] = mapped_column(String(100))
    reason_code: Mapped[str | None] = mapped_column(String(64))
    resolved_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )


class DrugDataProvider(Base):
    __tablename__ = "drug_data_providers"
    __table_args__ = (
        CheckConstraint(
            "availability_status IN ('available', 'unavailable', 'stale', 'unknown')",
            name="availability_status",
        ),
        CheckConstraint(
            "length(trim(provider_name)) > 0 AND length(trim(dataset_name)) > 0",
            name="provider_dataset_name_not_blank",
        ),
    )

    provider_key: Mapped[str] = mapped_column(String(50), primary_key=True)
    dataset_name: Mapped[str] = mapped_column(String(200), nullable=False)
    provider_name: Mapped[str] = mapped_column(String(200), nullable=False)
    jurisdiction: Mapped[str] = mapped_column(String(100), nullable=False)
    coverage_description: Mapped[str] = mapped_column(Text, nullable=False)
    access_url: Mapped[str] = mapped_column(String(1000), nullable=False)
    license_url: Mapped[str] = mapped_column(String(1000), nullable=False)
    license_summary: Mapped[str] = mapped_column(Text, nullable=False)
    structured_interactions: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    enabled: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=false()
    )
    dataset_version: Mapped[str | None] = mapped_column(String(100))
    data_updated_at: Mapped[datetime | None] = mapped_column(UTCDateTime())
    checked_at: Mapped[datetime | None] = mapped_column(UTCDateTime())
    availability_status: Mapped[str] = mapped_column(
        String(24), nullable=False, default="unknown"
    )
    safe_error_code: Mapped[str | None] = mapped_column(String(64))


class DrugInteractionRecord(Base):
    __tablename__ = "drug_interaction_records"
    __table_args__ = (
        CheckConstraint(
            "ingredient_a_id <> ingredient_b_id",
            name="interaction_ingredients_distinct",
        ),
        CheckConstraint(
            "length(trim(provider_record_id)) > 0 AND "
            "length(trim(dataset_version)) > 0 AND "
            "length(trim(source_reference_url)) > 0",
            name="interaction_provenance_required",
        ),
        UniqueConstraint(
            "provider_key",
            "dataset_version",
            "provider_record_id",
            name="uq_interaction_provider_version_record",
        ),
        Index(
            "ix_interactions_ingredient_pair",
            "ingredient_a_id",
            "ingredient_b_id",
        ),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    provider_key: Mapped[str] = mapped_column(
        ForeignKey("drug_data_providers.provider_key", ondelete="RESTRICT"),
        nullable=False,
    )
    dataset_version: Mapped[str] = mapped_column(String(100), nullable=False)
    provider_record_id: Mapped[str] = mapped_column(String(200), nullable=False)
    ingredient_a_id: Mapped[int] = mapped_column(
        ForeignKey("medication_identities.id", ondelete="RESTRICT"),
        nullable=False,
    )
    ingredient_b_id: Mapped[int] = mapped_column(
        ForeignKey("medication_identities.id", ondelete="RESTRICT"),
        nullable=False,
    )
    severity: Mapped[str | None] = mapped_column(String(100))
    description: Mapped[str | None] = mapped_column(Text)
    source_reference_url: Mapped[str] = mapped_column(String(1000), nullable=False)
    source_locator: Mapped[str | None] = mapped_column(String(500))
    imported_at: Mapped[datetime] = mapped_column(
        UTCDateTime(), nullable=False, default=utc_now
    )

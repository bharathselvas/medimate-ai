"""add drug identity and interaction provider foundation

Revision ID: d8b1c9a4016e
Revises: b573fa4356ab
Create Date: 2026-12-08 14:57:45.207455

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "d8b1c9a4016e"
down_revision: Union[str, Sequence[str], None] = "b573fa4356ab"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "drug_data_providers",
        sa.Column("provider_key", sa.String(length=50), nullable=False),
        sa.Column("dataset_name", sa.String(length=200), nullable=False),
        sa.Column("provider_name", sa.String(length=200), nullable=False),
        sa.Column("jurisdiction", sa.String(length=100), nullable=False),
        sa.Column("coverage_description", sa.Text(), nullable=False),
        sa.Column("access_url", sa.String(length=1000), nullable=False),
        sa.Column("license_url", sa.String(length=1000), nullable=False),
        sa.Column("license_summary", sa.Text(), nullable=False),
        sa.Column(
            "structured_interactions",
            sa.Boolean(),
            server_default=sa.text("0"),
            nullable=False,
        ),
        sa.Column(
            "enabled",
            sa.Boolean(),
            server_default=sa.text("0"),
            nullable=False,
        ),
        sa.Column("dataset_version", sa.String(length=100), nullable=True),
        sa.Column("data_updated_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("checked_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column(
            "availability_status",
            sa.String(length=24),
            server_default="unknown",
            nullable=False,
        ),
        sa.Column("safe_error_code", sa.String(length=64), nullable=True),
        sa.CheckConstraint(
            "availability_status IN ('available', 'unavailable', 'stale', 'unknown')",
            name="ck_drug_data_providers_availability_status",
        ),
        sa.CheckConstraint(
            "length(trim(provider_name)) > 0 AND length(trim(dataset_name)) > 0",
            name="ck_drug_data_providers_provider_dataset_name_not_blank",
        ),
        sa.PrimaryKeyConstraint("provider_key", name="pk_drug_data_providers"),
    )
    op.create_table(
        "medication_identities",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("provider_key", sa.String(length=50), nullable=False),
        sa.Column("provider_identifier", sa.String(length=100), nullable=False),
        sa.Column("canonical_name", sa.String(length=500), nullable=False),
        sa.Column("term_type", sa.String(length=24), nullable=False),
        sa.Column("brand_name", sa.String(length=200), nullable=True),
        sa.Column("generic_name", sa.String(length=500), nullable=True),
        sa.Column("strength", sa.String(length=200), nullable=True),
        sa.Column("dosage_form", sa.String(length=200), nullable=True),
        sa.Column("route", sa.String(length=100), nullable=True),
        sa.Column("source_url", sa.String(length=1000), nullable=False),
        sa.Column("provider_version", sa.String(length=100), nullable=True),
        sa.Column("observed_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "length(trim(provider_identifier)) > 0",
            name="ck_medication_identities_provider_identifier_not_blank",
        ),
        sa.CheckConstraint(
            "length(trim(canonical_name)) > 0",
            name="ck_medication_identities_canonical_name_not_blank",
        ),
        sa.ForeignKeyConstraint(
            ["provider_key"],
            ["drug_data_providers.provider_key"],
            name="fk_medication_identities_provider_key_drug_data_providers",
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name="pk_medication_identities"),
        sa.UniqueConstraint(
            "provider_key",
            "provider_identifier",
            name="uq_medication_identities_provider_identifier",
        ),
    )
    op.create_index(
        "ix_medication_identities_term_type",
        "medication_identities",
        ["term_type"],
    )
    op.create_table(
        "medication_identity_ingredients",
        sa.Column("identity_id", sa.Integer(), nullable=False),
        sa.Column("ingredient_identity_id", sa.Integer(), nullable=False),
        sa.CheckConstraint(
            "identity_id <> ingredient_identity_id",
            name="ck_medication_identity_ingredients_identity_ingredient_not_self",
        ),
        sa.ForeignKeyConstraint(
            ["identity_id"],
            ["medication_identities.id"],
            name="fk_medication_identity_ingredients_identity_id_medication_identities",
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["ingredient_identity_id"],
            ["medication_identities.id"],
            name="fk_medication_identity_ingredients_ingredient_identity_id_medication_identities",
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint(
            "identity_id",
            "ingredient_identity_id",
            name="pk_medication_identity_ingredients",
        ),
    )
    op.create_index(
        "ix_identity_ingredients_ingredient",
        "medication_identity_ingredients",
        ["ingredient_identity_id"],
    )
    op.create_table(
        "medication_identity_resolutions",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("medication_id", sa.Integer(), nullable=False),
        sa.Column("identity_id", sa.Integer(), nullable=True),
        sa.Column("provider_key", sa.String(length=50), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("original_medicine_name", sa.String(length=200), nullable=False),
        sa.Column("candidate_identities", sa.JSON(), nullable=False),
        sa.Column("provider_version", sa.String(length=100), nullable=True),
        sa.Column("reason_code", sa.String(length=64), nullable=True),
        sa.Column("resolved_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "status IN ('resolved', 'ambiguous', 'unresolved', 'unavailable')",
            name="ck_medication_identity_resolutions_identity_resolution_status",
        ),
        sa.CheckConstraint(
            "(status = 'resolved' AND identity_id IS NOT NULL) OR "
            "(status <> 'resolved' AND identity_id IS NULL)",
            name=(
                "ck_medication_identity_resolutions_"
                "identity_resolution_identity_consistency"
            ),
        ),
        sa.ForeignKeyConstraint(
            ["identity_id"],
            ["medication_identities.id"],
            name="fk_medication_identity_resolutions_identity_id_medication_identities",
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["provider_key"],
            ["drug_data_providers.provider_key"],
            name=(
                "fk_medication_identity_resolutions_provider_key_" "drug_data_providers"
            ),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["medication_id"],
            ["medications.id"],
            name="fk_medication_identity_resolutions_medication_id_medications",
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name="pk_medication_identity_resolutions"),
        sa.UniqueConstraint("medication_id"),
    )
    op.create_index(
        "ix_identity_resolutions_status",
        "medication_identity_resolutions",
        ["status"],
    )
    op.create_table(
        "drug_interaction_records",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("provider_key", sa.String(length=50), nullable=False),
        sa.Column("dataset_version", sa.String(length=100), nullable=False),
        sa.Column("provider_record_id", sa.String(length=200), nullable=False),
        sa.Column("ingredient_a_id", sa.Integer(), nullable=False),
        sa.Column("ingredient_b_id", sa.Integer(), nullable=False),
        sa.Column("severity", sa.String(length=100), nullable=True),
        sa.Column("description", sa.Text(), nullable=True),
        sa.Column("source_reference_url", sa.String(length=1000), nullable=False),
        sa.Column("source_locator", sa.String(length=500), nullable=True),
        sa.Column("imported_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "ingredient_a_id <> ingredient_b_id",
            name="ck_drug_interaction_records_interaction_ingredients_distinct",
        ),
        sa.CheckConstraint(
            "length(trim(provider_record_id)) > 0 AND "
            "length(trim(dataset_version)) > 0 AND "
            "length(trim(source_reference_url)) > 0",
            name="ck_drug_interaction_records_interaction_provenance_required",
        ),
        sa.ForeignKeyConstraint(
            ["ingredient_a_id"],
            ["medication_identities.id"],
            name="fk_drug_interaction_records_ingredient_a_id_medication_identities",
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["ingredient_b_id"],
            ["medication_identities.id"],
            name="fk_drug_interaction_records_ingredient_b_id_medication_identities",
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["provider_key"],
            ["drug_data_providers.provider_key"],
            name="fk_drug_interaction_records_provider_key_drug_data_providers",
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name="pk_drug_interaction_records"),
        sa.UniqueConstraint(
            "provider_key",
            "dataset_version",
            "provider_record_id",
            name="uq_interaction_provider_version_record",
        ),
    )
    op.create_index(
        "ix_interactions_ingredient_pair",
        "drug_interaction_records",
        ["ingredient_a_id", "ingredient_b_id"],
    )
    op.bulk_insert(
        sa.table(
            "drug_data_providers",
            sa.column("provider_key", sa.String()),
            sa.column("dataset_name", sa.String()),
            sa.column("provider_name", sa.String()),
            sa.column("jurisdiction", sa.String()),
            sa.column("coverage_description", sa.Text()),
            sa.column("access_url", sa.String()),
            sa.column("license_url", sa.String()),
            sa.column("license_summary", sa.Text()),
            sa.column("structured_interactions", sa.Boolean()),
            sa.column("enabled", sa.Boolean()),
            sa.column("availability_status", sa.String()),
        ),
        [
            {
                "provider_key": "rxnorm",
                "dataset_name": "RxNorm",
                "provider_name": "U.S. National Library of Medicine RxNorm API",
                "jurisdiction": "United States",
                "coverage_description": (
                    "Medication terminology and product-to-ingredient mappings; "
                    "not a structured drug-interaction dataset."
                ),
                "access_url": "https://rxnav.nlm.nih.gov/RxNormAPIs.html",
                "license_url": ("https://lhncbc.nlm.nih.gov/RxNav/TermsofService.html"),
                "license_summary": (
                    "RxNorm API use is free under NLM terms; attribution is "
                    "requested. Full data downloads have separate UMLS terms."
                ),
                "structured_interactions": False,
                "enabled": False,
                "availability_status": "unknown",
            }
        ],
    )


def downgrade() -> None:
    connection = op.get_bind()
    if connection.execute(
        sa.text(
            "SELECT 1 FROM drug_data_providers "
            "WHERE provider_key <> 'rxnorm' LIMIT 1"
        )
    ).first():
        raise RuntimeError(
            "Cannot remove drug-safety provider metadata while additional "
            "datasets are registered"
        )
    for table_name in (
        "drug_interaction_records",
        "medication_identity_resolutions",
        "medication_identity_ingredients",
        "medication_identities",
    ):
        if connection.execute(sa.text(f"SELECT 1 FROM {table_name} LIMIT 1")).first():
            raise RuntimeError(
                "Cannot remove drug-safety tables while normalized or "
                "interaction data exists"
            )

    op.drop_index(
        "ix_interactions_ingredient_pair",
        table_name="drug_interaction_records",
    )
    op.drop_table("drug_interaction_records")
    op.drop_index(
        "ix_identity_resolutions_status",
        table_name="medication_identity_resolutions",
    )
    op.drop_table("medication_identity_resolutions")
    op.drop_index(
        "ix_identity_ingredients_ingredient",
        table_name="medication_identity_ingredients",
    )
    op.drop_table("medication_identity_ingredients")
    op.drop_index(
        "ix_medication_identities_term_type",
        table_name="medication_identities",
    )
    op.drop_table("medication_identities")
    op.drop_table("drug_data_providers")

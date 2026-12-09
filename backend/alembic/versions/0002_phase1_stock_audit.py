"""Add stock transaction unit and dose event reference.

Revision ID: 0002_phase1_stock_audit
Revises: 0001_initial_web_schema
"""
from alembic import op
import sqlalchemy as sa

revision = "0002_phase1_stock_audit"
down_revision = "0001_initial_web_schema"
branch_labels = None
depends_on = None


def upgrade():
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("stock_transactions")}
    if "unit" not in columns:
        op.add_column("stock_transactions", sa.Column("unit", sa.String(60), nullable=False, server_default=""))
    if "dose_event_id" not in columns:
        # Intentionally no FK cascade: this is an audit link and historical ledger rows
        # must not be deleted if a dose record is ever removed by an administrator.
        op.add_column("stock_transactions", sa.Column("dose_event_id", sa.Integer(), nullable=True))
    indexes = {index["name"] for index in sa.inspect(op.get_bind()).get_indexes("stock_transactions")}
    if "ix_stock_transactions_dose_event_id" not in indexes:
        op.create_index("ix_stock_transactions_dose_event_id", "stock_transactions", ["dose_event_id"])


def downgrade():
    raise RuntimeError("This additive migration cannot be downgraded without discarding stock audit data")

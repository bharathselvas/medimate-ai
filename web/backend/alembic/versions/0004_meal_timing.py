"""Add meal_timing column to medications table.

Revision ID: 0004_meal_timing
Revises: 0003_notifications
"""
from alembic import op
import sqlalchemy as sa

revision = "0004_meal_timing"
down_revision = "0003_notifications"
branch_labels = None
depends_on = None


def upgrade():
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("medications")}
    if "meal_timing" not in columns:
        op.add_column("medications", sa.Column("meal_timing", sa.String(40), nullable=False, server_default=""))


def downgrade():
    op.drop_column("medications", "meal_timing")

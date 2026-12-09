"""initial MediMate AI Web schema

Revision ID: 0001_initial_web_schema
Revises:
Create Date: 2026-12-09
"""
from alembic import op
from app.main import Base

revision = "0001_initial_web_schema"
down_revision = None
branch_labels = None
depends_on = None

def upgrade():
    # Metadata is the canonical normalized schema and includes ownership/index/
    # foreign-key constraints. Alembic records this initial deployed revision.
    bind = op.get_bind()
    Base.metadata.create_all(bind=bind)

def downgrade():
    bind = op.get_bind()
    Base.metadata.drop_all(bind=bind)


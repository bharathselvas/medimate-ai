"""Add notification preferences, push subscriptions, and delivery history.

Revision ID: 0003_notifications
Revises: 0002_phase1_stock_audit
"""
from alembic import op
from app.main import Base

revision = "0003_notifications"
down_revision = "0002_phase1_stock_audit"
branch_labels = None
depends_on = None


def upgrade():
    bind = op.get_bind()
    Base.metadata.create_all(bind=bind)


def downgrade():
    op.drop_table("notification_deliveries")
    op.drop_table("push_subscriptions")
    op.drop_table("notification_preferences")

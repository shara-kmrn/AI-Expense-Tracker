"""Add persistent in-app notifications."""

import sqlalchemy as sa
from alembic import op

revision = "0014"
down_revision = "0013"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "financial_notifications",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("type", sa.String(32), nullable=False),
        sa.Column("severity", sa.String(8), nullable=False),
        sa.Column("title", sa.String(120), nullable=False),
        sa.Column("entity_type", sa.String(20), nullable=False),
        sa.Column("entity_id", sa.Uuid(), nullable=False),
        sa.Column("event_key", sa.String(160), nullable=False),
        sa.Column("event_date", sa.Date(), nullable=False),
        sa.Column("read_at", sa.DateTime(timezone=True)),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.UniqueConstraint("user_id", "event_key", name="uq_notification_owner_event"),
    )
    table = "financial_notifications"
    op.create_index("ix_notification_history", table, ["user_id", "created_at", "id"])
    op.create_index("ix_notification_entity", table, ["user_id", "entity_type", "entity_id"])
    op.create_index("ix_notification_unread", table, ["user_id", "created_at", "id"],
                    postgresql_where=sa.text("read_at IS NULL"))


def downgrade():
    op.execute("LOCK TABLE financial_notifications IN ACCESS EXCLUSIVE MODE")
    if op.get_bind().scalar(sa.text("SELECT EXISTS (SELECT 1 FROM financial_notifications)")):
        raise RuntimeError("Cannot downgrade while notification history exists.")
    op.drop_table("financial_notifications")

"""Add owner-scoped application settings."""

import sqlalchemy as sa
from alembic import op

revision = "0013"
down_revision = "0012"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "user_settings",
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("theme_mode", sa.String(6), nullable=False, server_default="DARK"),
        sa.Column("currency", sa.String(3), nullable=False, server_default="LKR"),
        *(
            sa.Column(name, sa.Boolean(), nullable=False, server_default=sa.true())
            for name in (
                "notifications_enabled", "budget_warning", "budget_overspending",
                "bill_reminder", "bill_overdue", "savings_milestone", "recurring_reminder",
            )
        ),
        sa.Column("bill_reminder_days", sa.Integer(), nullable=False, server_default="3"),
        sa.Column("version", sa.Integer(), nullable=False, server_default="1"),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False, server_default=sa.func.now()),
        sa.CheckConstraint("theme_mode IN ('DARK', 'LIGHT', 'SYSTEM')", name="ck_settings_theme"),
        sa.CheckConstraint("currency = 'LKR'", name="ck_settings_currency"),
        sa.CheckConstraint("bill_reminder_days BETWEEN 0 AND 30", name="ck_settings_lead_time"),
        sa.CheckConstraint("version >= 1", name="ck_settings_version"),
    )


def downgrade():
    op.execute("LOCK TABLE user_settings IN ACCESS EXCLUSIVE MODE")
    if op.get_bind().scalar(sa.text("SELECT EXISTS (SELECT 1 FROM user_settings)")):
        raise RuntimeError("Cannot downgrade while user settings exist.")
    op.drop_table("user_settings")

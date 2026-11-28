"""Create monthly budget planning records."""

from alembic import op
from alembic.util import CommandError
import sqlalchemy as sa

revision = "0009"
down_revision = "0008"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "budgets",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("scope", sa.String(8), nullable=False),
        sa.Column("category_id", sa.Uuid()),
        sa.Column("month", sa.Date(), nullable=False),
        sa.Column("amount", sa.Numeric(18, 2), nullable=False),
        sa.Column("currency", sa.String(3), server_default="LKR", nullable=False),
        sa.Column("warning_threshold", sa.Integer(), server_default="80", nullable=False),
        sa.Column("version", sa.Integer(), server_default="1", nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("archived_at", sa.DateTime(timezone=True)),
        sa.ForeignKeyConstraint(
            ["user_id", "category_id"], ["categories.user_id", "categories.id"],
            name="fk_budgets_category_owner", deferrable=True, initially="DEFERRED",
        ),
        sa.CheckConstraint(
            "(scope = 'OVERALL' AND category_id IS NULL) OR (scope = 'CATEGORY' AND category_id IS NOT NULL)",
            name="ck_budgets_scope",
        ),
        sa.CheckConstraint("extract(day FROM month) = 1", name="ck_budgets_month"),
        sa.CheckConstraint("amount > 0 AND amount <= 9999999999999999.99", name="ck_budgets_amount"),
        sa.CheckConstraint("currency = 'LKR'", name="ck_budgets_currency"),
        sa.CheckConstraint("warning_threshold BETWEEN 1 AND 100", name="ck_budgets_warning"),
        sa.CheckConstraint("version > 0", name="ck_budgets_version"),
    )
    op.create_index("uq_budgets_overall", "budgets", ["user_id", "month"], unique=True,
                    postgresql_where=sa.text("archived_at IS NULL AND category_id IS NULL"))
    op.create_index("uq_budgets_category", "budgets", ["user_id", "month", "category_id"], unique=True,
                    postgresql_where=sa.text("archived_at IS NULL AND category_id IS NOT NULL"))
    op.create_index("ix_budgets_history", "budgets", ["user_id", "month", "scope", "id"])


def downgrade():
    db = op.get_bind()
    db.execute(sa.text("LOCK TABLE budgets IN ACCESS EXCLUSIVE MODE"))
    if db.scalar(sa.text("SELECT EXISTS (SELECT 1 FROM budgets)")):
        raise CommandError("Budget history exists. Remove data through a reviewed migration before downgrade.")
    op.drop_table("budgets")

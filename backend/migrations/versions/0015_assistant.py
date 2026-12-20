"""Owner-scoped assistant history."""
import sqlalchemy as sa
from alembic import op

revision = "0015"
down_revision = "0014"


def upgrade():
    op.create_table(
        "assistant_conversations",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("turns", sa.Integer(), server_default="0", nullable=False),
    )
    op.create_index("ix_chat_owner", "assistant_conversations", ["user_id", "updated_at", "id"])
    op.create_table(
        "assistant_messages",
        sa.Column("conversation_id", sa.Uuid(), sa.ForeignKey("assistant_conversations.id", ondelete="CASCADE"),
                  primary_key=True),
        sa.Column("position", sa.Integer(), primary_key=True),
        sa.Column("role", sa.String(9), nullable=False),
        sa.Column("content", sa.String(6000), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )


def downgrade():
    if op.get_bind().scalar(sa.text("SELECT EXISTS (SELECT 1 FROM assistant_conversations)")):
        raise RuntimeError("Cannot downgrade with saved conversations")
    op.drop_table("assistant_messages")
    op.drop_table("assistant_conversations")

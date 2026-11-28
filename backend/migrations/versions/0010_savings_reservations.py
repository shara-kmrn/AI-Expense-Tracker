"""Store savings goals, immutable reservation movements and wallet totals."""

from alembic import op
from alembic.util import CommandError
import sqlalchemy as sa

revision = "0010"
down_revision = "0009"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("wallets", sa.Column("reserved_balance", sa.Numeric(18, 2), nullable=False, server_default="0"))
    op.create_check_constraint("ck_wallets_reserved_balance", "wallets", "reserved_balance BETWEEN 0 AND current_balance")
    op.execute("""
        CREATE TABLE savings_goals (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            name varchar(120) NOT NULL, description varchar(1000), target numeric(18,2) NOT NULL,
            currency varchar(3) NOT NULL DEFAULT 'LKR', target_date date, icon varchar(24) NOT NULL,
            color varchar(7) NOT NULL, version integer NOT NULL DEFAULT 1, archived_at timestamptz,
            created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT uq_savings_goal_owner UNIQUE (user_id,id),
            CONSTRAINT ck_savings_goal_money CHECK (target > 0 AND currency = 'LKR'),
            CONSTRAINT ck_savings_goal_version CHECK (version > 0)
        )
    """)
    op.create_index("ix_savings_goal_history", "savings_goals", ["user_id", "created_at", "id"])
    op.execute("""
        CREATE TABLE savings_movements (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            goal_id uuid NOT NULL, wallet_id uuid NOT NULL, kind varchar(12) NOT NULL,
            amount numeric(18,2) NOT NULL, currency varchar(3) NOT NULL DEFAULT 'LKR',
            movement_date date NOT NULL, note varchar(1000), created_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT fk_savings_movement_goal FOREIGN KEY (user_id,goal_id) REFERENCES savings_goals(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_savings_movement_wallet FOREIGN KEY (user_id,wallet_id) REFERENCES wallets(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT ck_savings_movement_kind CHECK (kind IN ('CONTRIBUTION','RELEASE')),
            CONSTRAINT ck_savings_movement_money CHECK (amount > 0 AND currency = 'LKR')
        )
    """)
    op.create_index("ix_savings_movement_history", "savings_movements", ["user_id", "goal_id", "created_at", "id"])
    op.create_index("ix_savings_movement_position", "savings_movements", ["user_id", "goal_id", "wallet_id"])
    op.execute("""
        CREATE TABLE savings_replays (
            user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE, operation varchar(12) NOT NULL,
            key uuid NOT NULL, fingerprint varchar(64) NOT NULL, response jsonb NOT NULL,
            PRIMARY KEY (user_id,operation,key),
            CONSTRAINT ck_savings_replay_operation CHECK (operation IN ('CONTRIBUTION','RELEASE'))
        )
    """)


def downgrade():
    db = op.get_bind()
    db.execute(sa.text("LOCK TABLE wallets, savings_goals, savings_movements, savings_replays IN ACCESS EXCLUSIVE MODE"))
    if db.scalar(sa.text("""SELECT EXISTS (SELECT 1 FROM savings_goals)
        OR EXISTS (SELECT 1 FROM savings_movements) OR EXISTS (SELECT 1 FROM savings_replays)
        OR EXISTS (SELECT 1 FROM wallets WHERE reserved_balance <> 0)""")):
        raise CommandError("Savings history exists. Financial reconciliation is required before downgrade.")
    op.drop_table("savings_replays")
    op.drop_table("savings_movements")
    op.drop_table("savings_goals")
    op.drop_constraint("ck_wallets_reserved_balance", "wallets", type_="check")
    op.drop_column("wallets", "reserved_balance")

"""Store recurring schedules, completed occurrences, and execution replays."""

from alembic import op
from alembic.util import CommandError
import sqlalchemy as sa

revision = "0011"
down_revision = "0010"
branch_labels = None
depends_on = None


def upgrade():
    op.create_unique_constraint("uq_incomes_owner_id", "incomes", ["user_id", "id"])
    op.create_unique_constraint("uq_expenses_owner_id", "expenses", ["user_id", "id"])
    op.execute("""
        CREATE TABLE recurring_schedules (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            kind varchar(7) NOT NULL, title varchar(120) NOT NULL, amount numeric(18,2) NOT NULL,
            currency varchar(3) NOT NULL DEFAULT 'LKR', wallet_id uuid NOT NULL, category_id uuid NOT NULL,
            note varchar(1000), frequency varchar(7) NOT NULL, start_date date NOT NULL,
            end_date date, next_date date, status varchar(9) NOT NULL DEFAULT 'ACTIVE',
            version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(),
            updated_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT uq_recurring_owner UNIQUE (user_id,id),
            CONSTRAINT fk_recurring_wallet FOREIGN KEY (user_id,wallet_id) REFERENCES wallets(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_recurring_category FOREIGN KEY (user_id,category_id) REFERENCES categories(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT ck_recurring_amount CHECK (kind IN ('INCOME','EXPENSE') AND amount > 0 AND currency = 'LKR'),
            CONSTRAINT ck_recurring_frequency CHECK (frequency IN ('DAILY','WEEKLY','MONTHLY','YEARLY')),
            CONSTRAINT ck_recurring_lifecycle CHECK (status IN ('ACTIVE','PAUSED','CANCELLED','FINISHED') AND version > 0),
            CONSTRAINT ck_recurring_dates CHECK (end_date IS NULL OR end_date >= start_date)
        )
    """)
    op.create_index("ix_recurring_due", "recurring_schedules", ["user_id", "status", "next_date", "id"])
    op.execute("""
        CREATE TABLE recurring_occurrences (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            schedule_id uuid NOT NULL, occurrence_date date NOT NULL, income_id uuid, expense_id uuid,
            processed_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT uq_recurring_occurrence_date UNIQUE (schedule_id,occurrence_date),
            CONSTRAINT uq_recurring_income UNIQUE (income_id),
            CONSTRAINT uq_recurring_expense UNIQUE (expense_id),
            CONSTRAINT fk_recurring_occurrence_schedule FOREIGN KEY (user_id,schedule_id)
                REFERENCES recurring_schedules(user_id,id) DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_recurring_occurrence_income FOREIGN KEY (user_id,income_id)
                REFERENCES incomes(user_id,id) DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_recurring_occurrence_expense FOREIGN KEY (user_id,expense_id)
                REFERENCES expenses(user_id,id) DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT ck_recurring_one_record CHECK ((income_id IS NULL) <> (expense_id IS NULL))
        )
    """)
    op.create_index("ix_recurring_occurrence_history", "recurring_occurrences", ["user_id", "schedule_id", "occurrence_date"])
    op.execute("""
        CREATE TABLE recurring_replays (
            user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE, key uuid NOT NULL,
            fingerprint varchar(64) NOT NULL, response jsonb NOT NULL, PRIMARY KEY (user_id,key)
        )
    """)


def downgrade():
    db = op.get_bind()
    db.execute(sa.text("LOCK TABLE recurring_schedules, recurring_occurrences, recurring_replays IN ACCESS EXCLUSIVE MODE"))
    if db.scalar(sa.text("""SELECT EXISTS (SELECT 1 FROM recurring_schedules)
        OR EXISTS (SELECT 1 FROM recurring_occurrences) OR EXISTS (SELECT 1 FROM recurring_replays)""")):
        raise CommandError("Recurring history exists. Financial reconciliation is required before downgrade.")
    op.drop_table("recurring_replays")
    op.drop_table("recurring_occurrences")
    op.drop_table("recurring_schedules")
    op.drop_constraint("uq_expenses_owner_id", "expenses", type_="unique")
    op.drop_constraint("uq_incomes_owner_id", "incomes", type_="unique")

"""Store bills, immutable full payments and payment replays."""

from alembic import op
from alembic.util import CommandError
import sqlalchemy as sa

revision = "0012"
down_revision = "0011"
branch_labels = None
depends_on = None


def upgrade():
    op.execute("""
        CREATE TABLE bills (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title varchar(120) NOT NULL, provider varchar(120), description varchar(1000),
            amount numeric(18,2) NOT NULL, currency varchar(3) NOT NULL DEFAULT 'LKR',
            due_date date NOT NULL, category_id uuid NOT NULL, preferred_wallet_id uuid,
            status varchar(9) NOT NULL DEFAULT 'UNPAID', version integer NOT NULL DEFAULT 1,
            created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT uq_bills_owner UNIQUE (user_id,id),
            CONSTRAINT fk_bills_category FOREIGN KEY (user_id,category_id) REFERENCES categories(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_bills_wallet FOREIGN KEY (user_id,preferred_wallet_id) REFERENCES wallets(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT ck_bills_amount CHECK (amount > 0 AND currency = 'LKR'),
            CONSTRAINT ck_bills_state CHECK (status IN ('UNPAID','PAID','CANCELLED') AND version > 0)
        )
    """)
    op.create_index("ix_bills_due", "bills", ["user_id", "status", "due_date", "id"])
    op.execute("""
        CREATE TABLE bill_payments (
            id uuid PRIMARY KEY, user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            bill_id uuid NOT NULL, wallet_id uuid NOT NULL, expense_id uuid NOT NULL,
            amount numeric(18,2) NOT NULL, currency varchar(3) NOT NULL DEFAULT 'LKR',
            payment_date date NOT NULL, note varchar(1000), created_at timestamptz NOT NULL DEFAULT now(),
            CONSTRAINT uq_bill_payment_bill UNIQUE (bill_id),
            CONSTRAINT uq_bill_payment_expense UNIQUE (expense_id),
            CONSTRAINT fk_bill_payment_bill FOREIGN KEY (user_id,bill_id) REFERENCES bills(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_bill_payment_wallet FOREIGN KEY (user_id,wallet_id) REFERENCES wallets(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT fk_bill_payment_expense FOREIGN KEY (user_id,expense_id) REFERENCES expenses(user_id,id)
                DEFERRABLE INITIALLY DEFERRED,
            CONSTRAINT ck_bill_payment_money CHECK (amount > 0 AND currency = 'LKR')
        )
    """)
    op.execute("""
        CREATE TABLE bill_payment_replays (
            user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE, key uuid NOT NULL,
            fingerprint varchar(64) NOT NULL, response jsonb NOT NULL, PRIMARY KEY (user_id,key)
        )
    """)


def downgrade():
    db = op.get_bind()
    db.execute(sa.text("LOCK TABLE bills, bill_payments, bill_payment_replays IN ACCESS EXCLUSIVE MODE"))
    if db.scalar(sa.text("""SELECT EXISTS (SELECT 1 FROM bills)
        OR EXISTS (SELECT 1 FROM bill_payments) OR EXISTS (SELECT 1 FROM bill_payment_replays)""")):
        raise CommandError("Bill history exists. Financial reconciliation is required before downgrade.")
    op.drop_table("bill_payment_replays")
    op.drop_table("bill_payments")
    op.drop_table("bills")

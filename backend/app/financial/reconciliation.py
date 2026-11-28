from sqlalchemy import text

WALLET_DISCREPANCIES = text("""
    WITH credits AS (
        SELECT user_id, wallet_id, sum(amount) AS total
        FROM incomes WHERE deleted_at IS NULL GROUP BY user_id, wallet_id
    ), debits AS (
        SELECT user_id, wallet_id, sum(amount) AS total
        FROM expenses WHERE deleted_at IS NULL GROUP BY user_id, wallet_id
    ), movements AS (
        SELECT user_id, destination_wallet_id AS wallet_id, amount FROM wallet_transfers
        UNION ALL
        SELECT user_id, source_wallet_id AS wallet_id, -amount FROM wallet_transfers
    ), transfer_net AS (
        SELECT user_id, wallet_id, sum(amount) AS total
        FROM movements GROUP BY user_id, wallet_id
    )
    SELECT count(*)
    FROM wallets w
    LEFT JOIN credits i ON i.user_id = w.user_id AND i.wallet_id = w.id
    LEFT JOIN debits e ON e.user_id = w.user_id AND e.wallet_id = w.id
    LEFT JOIN transfer_net t ON t.user_id = w.user_id AND t.wallet_id = w.id
    WHERE w.current_balance <> w.opening_balance + coalesce(i.total, 0) - coalesce(e.total, 0)
                              + coalesce(t.total, 0)
""")


def wallet_discrepancies(connection):
    return connection.scalar(WALLET_DISCREPANCIES)


RESERVATION_DISCREPANCIES = text("""
    WITH positions AS (
        SELECT user_id, goal_id, wallet_id,
               sum(CASE kind WHEN 'CONTRIBUTION' THEN amount ELSE -amount END) AS reserved
        FROM savings_movements GROUP BY user_id, goal_id, wallet_id
    ), wallet_totals AS (
        SELECT user_id, wallet_id, sum(reserved) AS reserved FROM positions GROUP BY user_id, wallet_id
    ), goal_totals AS (
        SELECT user_id, goal_id, sum(reserved) AS reserved FROM positions GROUP BY user_id, goal_id
    )
    SELECT (SELECT count(*) FROM positions WHERE reserved < 0)
        + (SELECT count(*) FROM wallets w LEFT JOIN wallet_totals t ON t.user_id = w.user_id AND t.wallet_id = w.id
           WHERE w.reserved_balance <> coalesce(t.reserved, 0) OR w.reserved_balance > w.current_balance)
        + (SELECT count(*) FROM savings_goals g JOIN goal_totals t ON t.user_id = g.user_id AND t.goal_id = g.id
           WHERE t.reserved > g.target OR (g.archived_at IS NOT NULL AND t.reserved <> 0))
""")


def reservation_discrepancies(connection):
    return connection.scalar(RESERVATION_DISCREPANCIES)


RECURRING_DISCREPANCIES = text("""
    SELECT count(*) FROM recurring_occurrences o
    JOIN recurring_schedules s ON s.user_id = o.user_id AND s.id = o.schedule_id
    LEFT JOIN bill_payments p ON p.user_id = o.user_id AND p.expense_id = o.expense_id
    WHERE (s.kind = 'INCOME') <> (o.income_id IS NOT NULL)
       OR o.occurrence_date < s.start_date OR (s.end_date IS NOT NULL AND o.occurrence_date > s.end_date)
       OR (s.next_date IS NOT NULL AND o.occurrence_date >= s.next_date) OR p.id IS NOT NULL
""")

BILL_DISCREPANCIES = text("""
    SELECT count(*) FROM bills b
    LEFT JOIN bill_payments p ON b.user_id = p.user_id AND b.id = p.bill_id
    LEFT JOIN expenses e ON p.user_id = e.user_id AND p.expense_id = e.id
    WHERE (b.status = 'PAID') <> (p.id IS NOT NULL)
       OR (p.id IS NOT NULL AND (e.id IS NULL OR e.deleted_at IS NOT NULL OR p.amount <> b.amount
           OR p.amount <> e.amount OR p.wallet_id <> e.wallet_id OR b.category_id <> e.category_id
           OR p.payment_date <> e.expense_date OR p.currency <> e.currency))
""")


def planning_discrepancies(connection):
    return (connection.scalar(RECURRING_DISCREPANCIES), connection.scalar(BILL_DISCREPANCIES))
